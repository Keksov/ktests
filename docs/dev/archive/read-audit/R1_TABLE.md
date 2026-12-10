# ktests read audit R1: inventory and classification (read-only, 2026-12-10)

Scope (card KTESTS-R1): the ktests submodule's `*.sh` and `tools/*.sh` (not tests/, templates/,
docs/). Method, classes and the facts are the kcl audit's (kcl/docs/dev/archive/read-audit/) and the
core audit's (../../../../docs/dev/read-audit-core/, §1.3 last-line fact), reused, not re-derived.

Method: an awk pass over every `read` / `mapfile` / `readarray` word outside comment lines, with
the enclosing function (134 hits), minus a regex string (ktest_env_signatures.sh:14) and a message
(gate.sh:1660), gives the call sites below; each was read in context (function, source of the
text, locale at the read, what uses the value). One row per line (a line with two or three reads,
`{ read a < f1; read b < f2; }`, is one row), as in the core table.

**Count: 132 call sites.**

| file | sites | A | B | C | D |
|---|---|---|---|---|---|
| ktest.sh, ktest_assertions.sh, ktest_source.sh, ktest_env_signatures.sh | 0 | – | – | – | – |
| ktest_core.sh | 1 | 1 | 0 | 0 | 0 |
| ktest_fixtures.sh | 4 | 4 | 0 | 0 | 0 |
| ktest_proc.sh | 23 | 22 | 1 | 0 | 0 |
| ktest_runner.sh | 20 | 16 | 4 | 0 | 0 |
| ktests.sh | 2 | 2 | 0 | 0 | 0 |
| tools/forkstorm.sh | 4 | 4 | 0 | 0 | 0 |
| tools/gate.sh | 62 | 59 | 3 | 0 | 0 |
| tools/strays.sh | 8 | 8 | 0 | 0 | 0 |
| tools/suitejob.sh | 1 | 1 | 0 | 0 | 0 |
| tools/timing_check.sh | 7 | 6 | 1 | 0 | 0 |
| **total** | **132** | **123** | **9** | **0** | **0** |

Classes: **A** safe (reason given); **B** bug 1 exposure (a printable / LF delimiter on text that can
end a line in a lone UTF-8 lead byte, or §1.3 at the last line); **C** bug 2 exposure (a timed read
of multibyte text); **D** other. No C site: the only timed reads (fixtures 262, runner 709, strays
243) are naps on a pty master nothing writes to; their value `_` is dropped. No D
site: nothing counts characters (`-n` / `-N`) on purpose.

## 0. The locale every read here runs in

`ktest.sh:42` exports `LC_ALL=C.UTF-8` at source time (§3 K1). `ktests.sh` sources ktest.sh, so the
runner, its threaded workers and every test file's shell (the wrapper `bash -c` sources ktest.sh
before the test file) run in C.UTF-8: every runner read is exposed on bash 5.1/5.2. The gate
(`tools/gate.sh`), `timing_check.sh`, `strays.sh` run in the caller's locale (on CI: LANG=C.UTF-8,
exposed). The child bash of gate.sh:844 runs under `env -i` (C: not exposed).

What a test can print reaches the runner's reads byte for byte: stdout and stderr of the file's
shell are one capture (`$( ... 2>&1 )`; NUL bytes are dropped by the command substitution). The
verdict itself is robust: the counts come from the counters through the nonce'd END marker and the
`__COUNTS__` lines (both ASCII, both found even when a lead-byte line is glued in front: control
003 of repro/runner_diag.sh), and the runner never parses `[FAIL]` text for a verdict. The one
false-PASS path is the T1 abort check of a bash fatal diagnostic (runner:197, below, proved).

## 1. The table

Legend. Hot: **file** = per test file attempt (the runner, sequential and threaded workers);
**run** = once per runner; **stop** = the group stop / settle scans; **proc** = the kt_proc_* API
(tests, strays, the runner's group code), per call; **tool** = gate / timing_check / forkstorm /
strays CLI. No read is per assertion (kt_test_* and the asserts have none). "Caller code" = test
code runs inside the read's scope: **no** for every site (all are parsers of text already in hand),
so a `local LC_ALL=C` would be possible anywhere; the proposed fixes need no locale at all.

### ktest_core.sh (1)

| Site | Function | Form | Source | Hot | Class | Why |
|---|---|---|---|---|---|---|
| 186 | kt_test_parse_counts | `IFS=':' read -r t p f <<<` | a `t:p:f` string | proc (tests only) | A | digits |

### ktest_fixtures.sh (4)

| Site | Function | Form | Source | Hot | Class | Why |
|---|---|---|---|---|---|---|
| 133 | kt_fixture_owner_mark | `while read -r a b c` < /proc/mounts | mount table | once per process | A | every line ends in the dump/pass digits; a non-ASCII mount path sits mid-line (IFS splits are not hit, R0) |
| 159, 161 | kt_fixture_stale_dir | `IFS= read -r mark < DIR.owner` (one line) | the owner mark ktests wrote: the `/` mount source | file (per leftover fixture dir) | A | a device name (Linux) or a Windows install path Cygwin/MSYS print as valid UTF-8: never a lone lead byte before the LF (§1.3) |
| 262 | kt_fixture_teardown | `read -t 0.3 -u FD _` | a pty master nobody writes | file (a failed rm only) | A | a nap: the value is dropped |

### ktest_proc.sh (23)

| Site | Function | Form | Source | Hot | Class | Why |
|---|---|---|---|---|---|---|
| 202 | _kt_proc_ps_try | `read -r -a w <<<` (default IFS) | line 1 of `LC_ALL=C ps -o KW= -p PID` | init (ps backend) | A | default IFS trims a §1.3 LF; only w[0] (the pid) is used |
| 299, 384, 463 | kt_proc_init, kt_proc_snapshot, _kt_proc_stat_field | `IFS= read -r l < /proc/PID/stat` | /proc | proc / stop | A | the stat line ends in digits; comm (it can hold a cut UTF-8 char) sits mid-line before `) ` |
| 308, 379 | kt_proc_init, kt_proc_snapshot | `read -r up _ < /proc/uptime` | /proc | proc | A | numbers |
| 369 | kt_proc_snapshot | three reads, /proc/PID/{ppid,pgid,sid} | cygwin /proc | stop (per pid) | A | numbers |
| 374, 395, 520, 662, 755 | snapshot, kt_proc_cmd, kt_proc_pids, kt_proc_pid0 | `mapfile -d '' -t` /proc/PID/cmdline | /proc | proc | A | mapfile is not hit (R0) |
| 412 | kt_proc_snapshot (ps backend) | `while read -r VARS... <<< "$__ktp_out"` | `TZ=UTC0 LC_ALL=C ps -A -ww -o pid= ... -o args=`: the last column is a command line | stop / proc on macOS, FreeBSD, other non-/proc systems | A (premise to verify, PLAN DK3) | ps runs under LC_ALL=C and escapes non-printable bytes in args (BSD/macOS ps: strvisx; procps: `?` — from their sources as remembered, unverified), so the column the read sees is ASCII. Not probed (no macOS/BSD host here; CI's rows there run 5.3). If a ps ever printed a raw lone lead byte at a row's end, the next process would vanish from the table (strays / group stop miss it) |
| 440 | kt_proc_snapshot | `while read -r pid sid <<<` | python3 os.getsid output | macOS | A | numbers |
| 472, 481, 490 | kt_proc_ppid / pgid / sid | `read -r REPLY < /proc/PID/x` | cygwin /proc | proc | A | numbers |
| 551 | _kt_proc_lsof_pipe | `while IFS= read -r l <<< "$2"` | `LC_ALL=C lsof -F ftdn` of one fd | proc (kt_proc_samepipe, macOS) | A | t/d fields ASCII, a pipe's n is `->0x...`; lsof escapes non-printable name bytes; macOS names are valid UTF-8 (APFS/HFS+) |
| 571 | _kt_proc_lsof_cwd | as 551, `-d cwd -Fn` | macOS | proc (strays' repo-cwd check) | A | as 551 (the n line is the last one: §1.3 would need a lone lead byte) |
| 586 | _kt_proc_pipeid | `while read -r u c p fd t x arrow y _ <<<` | `LC_ALL=C fstat -p PID` (FreeBSD) | proc | A | rows end in the R/W column; CMD and MOUNT sit mid-row |
| **634** | kt_proc_cwd (FreeBSD branch) | `while read -r _ _ l _ _ _ _ _ _ rest <<< "$o"` | `LC_ALL=C procstat -h -f PID`: NAME (a path, any bytes) ends each row | proc: strays' repo-cwd check of a `tests.sh` process (FreeBSD only) | **B (low)** | a row whose path ends in a lone lead byte (UFS takes any bytes) swallows the next row: the cwd row is then not found (REPLY ""), or a cwd ending so gets an LF plus the next row; strays then does not count the process as the repo's (a stray missed). FreeBSD with bash 5.1/5.2 only (CI's FreeBSD rows run 5.3); whether procstat's libxo text output escapes is unknown; not probed |
| 692 | kt_proc_winpid | `read -r REPLY < /proc/PID/winpid` | cygwin | stop | A | number |
| 718 | kt_proc_winkill | `IFS= read -r x < /proc/PID/winexename` | cygwin | stop (last resort) | A | a Windows path Cygwin prints as valid UTF-8; only the image name after the last `\` is used |

### ktest_runner.sh (20)

| Site | Function | Form | Source | Hot | Class | Why |
|---|---|---|---|---|---|---|
| 89 | kt_runner_parse_counts | `IFS=':' read -r _ t p f <<<` | a `__COUNTS__:t:p:f` line | file | A | ASCII, built by the framework |
| **128** | kt_runner_find_last_counts_line | `while IFS= read -r line \|\| [[ -n ]] ... <<< "${output%LF}"` | a capture (any bytes) | proc (exported API; the runner no longer calls it; tests 014/024/035/037 do) | **B (low)** | a lone-lead-byte line swallows the next: a `__COUNTS__` line after it is missed (proved: repro/runner_mech.sh (2), "" on 5.2) |
| 144 | kt_runner_find_first_counts_in_file | `while IFS= read -r line` < result file | the threaded result file | file (threaded) | A | line 1 is always a counts line (`echo "$counts_line"`; judge_capture folds a missing one into `__COUNTS__:t+1:...`); the loop returns there |
| **162** | kt_runner_print_output_without_counts | as 128 | a capture | file (failed files; info mode) | **B (cosmetic)** | a merged line is printed with its inner LF (bytes unchanged), but a `__COUNTS__` line glued under a lead-byte line is printed (proved: runner_mech (3)); an END marker glued so leaves an extra blank line |
| **197** | kt_runner_scan_capture | as 128 | the capture of the test file's shell (stdout + stderr) | **file** (every attempt, both modes) | **B (false PASS)** | a bash fatal diagnostic printed right after a line ending in a lone lead byte merges into it; KT_BASH_FATAL_DIAG_RE is anchored at `^`, so the T1 abort is missed: the file PASSes with a silently lower total (proved: repro/runner_diag.sh, 5.2.21 run `3 3 0 0` rc 0 where 5.3.15 gives `4 3 1 1` rc 1). END marker and counts are found anyway (control 003) |
| 317 | kt_runner_parse_selection | `IFS=',' read -ra <<<` | `-n 1,3-5` | run | A | digits; other words are refused by the regexes |
| 542 | kt_runner_iso_begin | `IFS= read -r mark < DIR/.kt_owner` | as fixtures 159 | run | A | as fixtures 159 |
| 546 | kt_runner_iso_begin | `while IFS= read -r f` < `find ... -name 'kt_iso.*' -mmin +1440` | paths | run | A | every line ends in an ASCII `kt_iso.<pid>[...]` name |
| 571 | kt_runner_iso_owner | /proc/mounts | | run | A | as fixtures 133 |
| 709 | kt_runner_group_end | `read -r -t 0.1 -u FD _` | pty master | stop | A | a nap |
| 758, 759, 764 | kt_runner_group_scan | /proc/PID/pgid, ppid, stat | cygwin /proc | stop | A | numbers; stat as 299 |
| 865 | kt_runner_proc_start | /proc/PID/stat | | stop | A | as 299 |
| 893, 896 | kt_runner_group_members | /proc/PID/pgid, stat | | stop | A | as above |
| 964 | kt_runner_group_watchdog | `IFS= read -r -u FD l` (untimed) | the runner's FIFO / coproc pipe | one per group | A | the runner never writes: only EOF counts; the value is unused |
| **1301** | kt_runner_filter_output | `while IFS= read -r line ... <<< "$output"` | the capture of a PASSING file (error mode) | file (every passing file) | **B (cosmetic)** | the line after a lone-lead-byte line is hidden from the error-mode display: a `[WARN]` / `[ERROR]` / diagnostic line is not shown, and the gate's warn count (from the printed log) misses it (proved: runner_mech (1)) |
| 1583, 1587 | kt_runner_execute_tests | `while IFS= read -r file` < <(find_tests \| grep) | test file paths | run | A | every line ends in `NNN_*.sh` |

### ktests.sh (2)

| Site | Function | Form | Source | Hot | Class | Why |
|---|---|---|---|---|---|---|
| 66 | _kt_summary_end | `mapfile -t` | the run's summary part | run | A | mapfile |
| 132 | (top level) | `while IFS= read -r file` < <(find_tests \| grep) | test file paths | run | A | as runner 1583 |

### tools/forkstorm.sh (4)

| Site | Function | Form | Source | Hot | Class | Why |
|---|---|---|---|---|---|---|
| 124, 150 | kt_storm_scan, _kt_storm_scan_pids | `mapfile -d '' -t` cmdline | /proc | tool | A | mapfile |
| 244 | _kt_storm_forklat | `mapfile -t` < <(sort -n) | numbers | tool | A | mapfile |
| 272 | _fs_load | `read -r TAG; while read -r line` < state file | forkstorm's own tag + pids | tool | A | ASCII |

### tools/gate.sh (62)

| Site | Function | Form | Source | Class | Why |
|---|---|---|---|---|---|
| 337 | _kt_gate_rt | /proc/mounts | | A | as fixtures 133 |
| 844 | kt_gate_bashes | `while read -r a b c` < /proc/mounts inside `env -i BASH -c` | | A | C locale (env -i) and as 133 |
| 347 | _kt_gate_readkv | `while IFS='=' read -r k v` < FILE | cells/NNN/result, seg-N.result (written by the gate, `_kt_gate_put`) | A | gate-authored values; the free-text `reason` ends in gate words, numbers or test file names (`.sh`); paths (bash_path, cwd, log) end in ASCII names; verdict and counts precede reason anyway |
| 359, 571, 845, 1022, 1661, 1922, 2229, 2236, 2295, 2519, 2522, 2534, 2537, 2541, 2672, 2856, 2867, 3066, 3099 | (19 sites) | `mapfile` (571, 3099 with `-d ''`) | logs, summaries, lists, cygpath output | A | mapfile is not hit (R0); the cell logs (test output) are read only this way |
| **606** | _kt_gate_chg_index | `while IFS= read -r line` < grep output | `kcl/X/Y.sh:<a kk.unit / kk.uses line>` (a source line, any bytes) | **B (low)** | a `kk.uses ... # commentaire` line ending in a Latin-1 byte swallows the next grep line: that unit (or uses list) is missing from the `--changed` index, so a change does not select its suite (proved: runner_mech (4), unit BB lost on 5.2). `--changed` is a local tool (workers' targeted runs); CI runs `all` |
| 617 | _kt_gate_chg_index | `read -r -a W <<<` (default IFS) | the `kk.uses` words | A | default IFS |
| 689, 991 | kt_gate_changed, kt_gate_repos | `while IFS=' =' read -r k v` < <(sed .gitmodules) | kbool's .gitmodules | A | ASCII submodule paths |
| 832 | kt_gate_bashes | `IFS=';' read -r -a list <<<` | KT_GATE_BASHES (bash paths) | A | a last path ending in a lone lead byte keeps the LF (§1.3) and then fails the `-f/-x` check with a usage error: loud, never a wrong run |
| 895, 1058, 1308, 1374, 2041, 2056, 2429, 2939, 2982, 3096, 3125 | (11 sites) | one-line reads | /proc/PID/{winpid,sid}, seg-N.pid, seg-N.wdpid | A | numbers |
| 928, 941, 1704 | kt_gate_rotate, kt_gate_compare_base | `read -r tag ver pid _ st cr rt` < DIR/.kt_gate | the gate's own marker | A | gate-authored; default IFS |
| 1485, 2249, 2690, 2957, 3141, 3149, 3168, 3200, 3214 | failfast, seg why / susp / cur / clog / ack | one-line reads | gate-authored one-liners (`cell I V (ver suite)`, `timeout I`, `run I DEADLINE`, `IDX SECONDS`, a path ending `log.txt`) | A | ASCII ends |
| 1664, 1673 | _kt_gate_cmp_read | `IFS=$'\x1f' read -r -a <<<` | a base cells.tsv line | A | §1.3 could keep an LF only in the last column (`reason`), which compare never uses |
| 1804, 1815, 1936, 1949 | kt_gate_compare, kt_gate_json | `IFS=$'\x1f' read -r ... <<<` | the gate's own US-joined compare records | A | last field a number, or empty after an ASCII suite name |
| 1913 | kt_gate_json | `IFS=/ read -r -a <<<` | the flaky list (test file names) | A | `.sh` ends |
| 2446 | _kt_gate_seg_hang | `read -r l < /proc/PID/wchan` | linux | A | kernel symbol |
| 2450 | _kt_gate_seg_hang | `while read -r p q` < `LC_ALL=C ps -o pid= -o wchan=` | | A | ASCII |
| 2467 | _kt_gate_seg_hang | `IFS= read -r l` < a runner result file | its line 1 (counts) | A | as runner 144 |
| **2564, 2573** | _kt_gate_seg_hang | `IFS='\|' read -r n el c <<< "${RD[j]}"` | `DEPTH\|ELAPSED\|COMMAND LINE` (any bytes) | **B (cosmetic, §1.3)** | a command line ending in a lone lead byte keeps the here-string's LF (and rc 1): a hang.txt row breaks in two (proved: runner_mech (5)) |

### tools/strays.sh (8), tools/suitejob.sh (1)

| Site | Function | Form | Source | Class | Why |
|---|---|---|---|---|---|
| strays 210 | _kt_strays_timeout_ms | `read -r -a w <<<` (default IFS) | a `timeout ...` command line | A | default IFS trims a §1.3 LF; only option words and the duration are used (regex-checked) |
| strays 243 | _kt_strays_nap | `read -r -t N -u FD _` | pty master | A | a nap |
| strays 274, 280, 304, 368 | _kt_strays_table, _kt_strays_stat, _kt_strays_self_chain | /proc uptime, ppid/pgid/sid, stat | cygwin /proc | A | numbers; stat as proc 299 |
| strays 283 | _kt_strays_table | `mapfile -d '' -t` cmdline | /proc | A | mapfile |
| strays 810 | (main) | /proc/mounts | | A | as fixtures 133 |
| suitejob 279 | _kt_suitejob_leaders_left | `IFS='\|' read -r w lab rep <<<` | `WINPID\|LABEL\|0/1` (own) | A | the last field is 0 or 1 |

### tools/timing_check.sh (7)

| Site | Function | Form | Source | Class | Why |
|---|---|---|---|---|---|
| 118, 170 | (spec), tc_mixed | `mapfile -t` < <(cygpath) | paths | A | mapfile |
| 183 | tc_rt | /proc/mounts | | A | as fixtures 133 |
| 196 | tc_rx_sweep | `read -r p r s` < DIR/owner | `PID RUNTIME START` (own) | A | digits last |
| 219 | tc_rx_signal | `read -r cp` < pid file | | A | number |
| 336 | (top level) | `IFS=',' read -r -a TC_LEVELS <<<` | `--storms 0,4,8` | A | digits |
| **388** | tc_run | `while IFS= read -r line ... <<< "$out"` | the runner's printed output of a case (`--verbosity info`: every test line) | **B (low)** | a lone-lead-byte line hides the next line: a `[FAIL]` line after it is not seen, so a run whose visible FAILs all match `--timing` is called TIMING-FAIL instead of FUNC-FAIL (a hidden functional failure), and its message is lost from the report (same form as runner 1301, proved there) |

## 2. B sites, one line each

- ktest_runner.sh:197 kt_runner_scan_capture — B (false PASS): a fatal diagnostic after a Latin-1 line is missed (proved)
- ktest_runner.sh:1301 kt_runner_filter_output — B (cosmetic): a passing file's `[WARN]` / diagnostic line hidden; the gate's warn count low (proved)
- ktest_runner.sh:162 kt_runner_print_output_without_counts — B (cosmetic): a `__COUNTS__` line printed (proved)
- ktest_runner.sh:128 kt_runner_find_last_counts_line — B (low, API helper): the counts line missed (proved)
- tools/timing_check.sh:388 tc_run — B (low): a `[FAIL]` line hidden, FUNC-FAIL reported as TIMING-FAIL
- tools/gate.sh:606 _kt_gate_chg_index — B (low): `--changed` loses a unit / uses line, a suite not selected (proved)
- tools/gate.sh:2564, 2573 _kt_gate_seg_hang — B (cosmetic, §1.3): an LF in a hang.txt row (proved)
- ktest_proc.sh:634 kt_proc_cwd (FreeBSD procstat) — B (low, unproved: no host): the cwd row lost, a stray missed

Premise to verify (counted A): ktest_proc.sh:412 kt_proc_snapshot, ps backend (PLAN DK3).

## 3. LC_ALL assignments in scope (card item 3)

Facts reused from the core audit §3; the ktests-specific ones re-probed here (repro/lcall_pin.sh,
Git-bash 5.3.15 and Cygwin 5.2.21, same results on both):
- `export LC_ALL=x` under a readonly LC_ALL is a builtin failing: message, rc 1, the script goes on
  (unlike a plain `LC_ALL=x`, which aborts up to the nearest eval, RA-1); under `set -e` it exits.
- a prefix on an external command (`LC_ALL=C /usr/bin/x`): readonly -> message outside the
  command's own redirection, the command runs; rejected -> one warning, the parent's locale is
  unchanged. `$(LC_ALL=C exec x)`: readonly -> message on the caller's stderr; rejected -> silent.
- `local LC_ALL=C` with a rejected LC_ALL from the environment (the shell already in C): every
  return warns.

| # | Site | Form | Path | Under a readonly LC_ALL | Under a rejected LC_ALL |
|---|---|---|---|---|---|
| K1 | **ktest.sh:42** (+ :43 `export LANG="C.UTF-8"`) | `export LC_ALL="C.UTF-8"` at source time, top level, unguarded | **every** test file's shell (the wrapper sources ktest.sh before the file), every ktests.sh runner and worker, every standalone `bash tests/X.sh`; every kbool suite inherits it | only a shell that made LC_ALL readonly BEFORE sourcing ktest.sh — never under the runner (the wrapper is a fresh `bash -c`; readonly does not cross exec; a second source returns early at the `_KTEST_SOURCED` guard). Then: `ktest.sh: line 42: LC_ALL: readonly variable` on stderr, the source goes on (rc 0), the file runs in the readonly locale (proved); under `set -e` the shell exits at line 42 (proved) | C.UTF-8 exists on glibc 2.35+ and the distros that patched it earlier, musl (any name), macOS, BSD, Cygwin, MSYS (kcl fv.video 011). Where it is missing (e.g. CentOS 7, glibc 2.17): the sourcing shell warns once and keeps its locale, every child bash warns at start and runs in C (proved with a stand-in name): no read bug there (bytes), but the corpus's character contract fails loudly. The pin is the reason the B rows reproduce on 5.1/5.2 everywhere |
| K2 | ktest_proc.sh:200, 405, 451, 536, 537, 585, 633, 639 | `$(LC_ALL=C exec ps / lsof / fstat / procstat ...)` | the ps backend only (macOS, BSD, other non-/proc systems); /proc platforms never run them | a message per call on the caller's stderr (not caught by the inner `2>/dev/null`); the tool runs in the readonly locale (412's premise then fails: args may come out raw) | silent (exec: no restore) |
| K3 | ktest_proc.sh:250 | `LC_ALL=C ps -ww -o pid= -p PID >/dev/null 2>&1` in the parent | kt_proc_init, ps backend, once per process | one message per process | one warning per process; the parent's locale unchanged |
| K4 | gate.sh:599, 602 (`LC_ALL=C grep` / `find`, --changed), 643 (`\| LC_ALL=C grep -q`, per deleted unit file), 2449 (`LC_ALL=C ps`, hang dump, ps backend), 2517 (`LC_ALL=C lsof`, hang dump) | prefix on external commands | gate launcher / segment | unreachable: gate.sh is executed, a readonly LC_ALL cannot come in | an environment LC_ALL setlocale refuses: one warning per call; the gate runs in C from its start anyway |
| K5 | gate.sh:1527 _kt_gate_jutf8 | `local LC_ALL=C` | summary.json, per string holding a byte >= 0x80 | unreachable (as K4) | one warning per call (proved: two calls, two warnings); the output is right (bytes either way) |
| K6 | gate.sh:308 _KT_GATE_ENV_KEEP (LANG kept, LC_ALL not); timing_check.sh:176 TC_ENV_ALLOW_RE (LANG, LC_*) | environment passing, no assignment | cells / `--bash` children | n/a | n/a |

No plain `LC_ALL=` assignment in scope (the RA-1 abort cannot happen); no `local LC_ALL` on a test
file's path.

## 4. Proof material (card item 4)

Scripts in `repro/` (each ends within 30 s; run from the kbool root; Cygwin:
`MSYS_NO_PATHCONV=1 C:/bin/cygwin64/bin/bash.exe -c 'export PATH=/usr/local/bin:/usr/bin; unset
MSYSTEM TMPDIR; cd /cygdrive/c/projects/kkbot/kbool && bash ktests/docs/dev/read-audit/repro/X.sh'`).

### runner_diag.sh (B, runner:197 — the false PASS)

001 prints `data: caf<E9>` then hits `$(( 1 / 0 ))` at file scope (no open test: only the
diagnostic shows the abort, as ktests 034 `b_filescope_div0`); 002 the same with `cafe` (control);
003 ends its output with the Latin-1 line (the END-marker control).

```
bash 5.3.15(2)-release
  single   rc=1  summary "9 7 2 1"  failed files: 001_LatinDiag.sh 002_AsciiDiag.sh
  threaded rc=1  summary "9 7 2 1"  failed files: 001_LatinDiag.sh 002_AsciiDiag.sh
  alone    rc=1  summary "4 3 1 1"  failed files: 001_LatinDiag.sh
      [FAIL] 001_LatinDiag.sh: source aborted (bash error at 001_LatinDiag.sh:4: 1 / 0 : division by 0 ...)
bash 5.2.21(1)-release
  single   rc=1  summary "8 7 1 1"  failed files: 002_AsciiDiag.sh
  threaded rc=1  summary "8 7 1 1"  failed files: 002_AsciiDiag.sh
  alone    rc=0  summary "3 3 0 0"  failed files: none
```

On 5.2 the run of 001 alone is GREEN (rc 0) with 3 tests where 5.3 counts 4 and fails it.

### runner_mech.sh (the other B sites through the real functions)

```
bash 5.3.15(2)-release
  (1) ktest_runner.sh:1301 filter_output, a passing file: the [WARN] line is shown (want shown)
  (2) ktest_runner.sh:128 find_last_counts_line: [__COUNTS__:9:9:0] (want [__COUNTS__:9:9:0])
  (3) ktest_runner.sh:162 print_output_without_counts: a counts line is dropped (want dropped)
  (4) gate.sh:606 _kt_gate_chg_index: units indexed: AA BB  (want AA BB)
  (5) gate.sh:2564 hang row split: rc=0 c=$'bash 001_x.sh caf\351' (want rc=0, no LF)
bash 5.2.21(1)-release
  (1) ktest_runner.sh:1301 filter_output, a passing file: the [WARN] line is HIDDEN (want shown)
  (2) ktest_runner.sh:128 find_last_counts_line: [] (want [__COUNTS__:9:9:0])
  (3) ktest_runner.sh:162 print_output_without_counts: a counts line is PRINTED (want dropped)
  (4) gate.sh:606 _kt_gate_chg_index: units indexed: AA  (want AA BB)
  (5) gate.sh:2564 hang row split: rc=1 c=$'bash 001_x.sh caf\351\n' (want rc=0, no LF)
```

### fixforms.sh (the proposed fix forms, PLAN §3)

```
bash 5.2.21(1)-release
  today: while IFS= read -r (want 4)           n=3 $'data: caf\351\n__COUNTS__:1:1:0' '' $'tail caf\351\n'
  word split, set -f, IFS=LF (blank dropped: 3) n=3 $'data: caf\351' __COUNTS__:1:1:0 $'tail caf\351'
  mapfile -t <<< (want 4)                      n=4 $'data: caf\351' __COUNTS__:1:1:0 '' $'tail caf\351'
  mapfile -t < <(printf) (want 4)              n=4 $'data: caf\351' __COUNTS__:1:1:0 '' $'tail caf\351'
  hang row: read, then c=${c%LF} (want no LF)  n=1 $'cmd caf\351'
```
(5.3.15: every row as wanted, the word split row also drops the blank line.)

### lcall_pin.sh (item 3) — results in §3 (both bashes alike).

## 5. Side finding (not a locale bug): the runner hangs on a 64 KiB here-string

The capture loops read the capture through a here-string (`done <<< "${output%$'\n'}"`, runner
:133, :171, :212; `<<< "$output"` :1322; timing_check `<<< "$out"`). A here-string payload of
65537..65664 bytes hangs bash on Git-bash / Cygwin / MSYS2 (memory note herestring-64k-hang). So a
test file whose captured output is 65536..65663 bytes hangs the runner there (the gate then calls
it TIMEOUT; not a false PASS). Proved (repro/runner_herestring64k.sh, each row under timeout(1)):

```
bash 5.3.15(2)-release / bash 5.2.21(1)-release (same on both)
  output  65000 bytes (here-string payload  65001): ok
  output  65600 bytes (here-string payload  65601): HANG
  output  70000 bytes (here-string payload  70001): ok
  ktests.sh, a test printing 60000 bytes: ok (rc 0)
  ktests.sh, a test printing 65500 bytes: HANG (killed by timeout)
```

The B fixes touch exactly these lines, so PLAN DK1 decides both together. Strays after the hang
probes: strays.sh list on Git-bash and on Cygwin said none, but `strays_win.ps1 -All` showed the
Git-bash ktests.sh of the last row still alive as a Windows process (timeout's KILL did not end
it; invisible to the runtime's /proc). It was stopped by pid (Stop-Process); afterwards both
checks report 0. Any old-code run of a 64K row on Git-bash needs that Windows-side check.
