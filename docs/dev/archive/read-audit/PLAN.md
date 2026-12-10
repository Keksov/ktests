# ktests read audit: plan (CLOSED 2026-12-11)

Status: CLOSED 2026-12-11. R2-T + R3-T (ktests 0a95783), the FreeBSD procstat fix (9fac137); CI 48659435824 green on 16 rows. Archived per the rule 2026-12-03. Was: R1 (inventory) done 2026-12-10, read-only (card KTESTS-R1). Next: owner decisions (§5),
then R2-T. Scope: ktests `*.sh` and `tools/*.sh` (not tests/, templates/, docs/). Method, classes,
fix forms and the owner's choices are the kcl audit's (kcl/docs/dev/archive/read-audit/) and the
core audit's (../../../../../docs/dev/archive/read-audit-core/PLAN.md, decisions D1-D8 taken 2026-12-10);
only what differs for ktests is asked again.

## 1. The bugs (facts reused, not re-probed)

1. Lead byte + LF (bash 5.1/5.2, UTF-8): a lone lead byte and the LF (or a printable delimiter)
   after it are one character; the line runs on into the next. Not hit: `-d ''`, `-N`, mapfile,
   IFS splits.
2. Timed read mid-character (every bash): bytes after the first are lost.
3. Lead byte + the LAST LF (core §1.3): rc 1, and the LF stays in the value when IFS holds no LF
   (every here-string).

ktests runs the whole corpus under `LC_ALL=C.UTF-8` (ktest.sh:42, sourced by the runner, its
workers and every test file), so every runner read is exposed on 5.1/5.2 rows; the gate and
timing_check run in the caller's locale (CI: C.UTF-8).

## 2. R1 result (R1_TABLE.md)

132 call sites: A 123, B 9, C 0, D 0. No C site (the three timed reads are naps whose value is
dropped); nothing counts characters on purpose.

Main risk, assessed: the verdict is robust against merged lines (counts come from the counters
through the nonce'd END marker and the `__COUNTS__` lines, found even with a Latin-1 line glued in
front; the runner never parses `[FAIL]` text). The ONE false-PASS path is the abort check:

- **ktest_runner.sh:197 kt_runner_scan_capture** — a bash fatal diagnostic printed right after a
  line ending in a lone lead byte merges into it, the `^`-anchored KT_BASH_FATAL_DIAG_RE misses
  it, and the file PASSes with a silently lower total. Proved (repro/runner_diag.sh): a file that
  prints `data: caf<E9>` and then hits `$(( 1 / 0 ))` at file scope is a green run `3 3 0 0` rc 0
  on Cygwin 5.2.21, `4 3 1 1` rc 1 (FAIL, "source aborted") on Git-bash 5.3.15.

Other B sites (all proved except 634): runner:1301 (a passing file's `[WARN]` / diagnostic hidden
from the display and from the gate's warn count), runner:162 (a `__COUNTS__` line printed), runner
:128 (API helper misses the counts line), timing_check.sh:388 (a hidden `[FAIL]` turns FUNC-FAIL
into TIMING-FAIL), gate.sh:606 (`--changed` loses a unit, a suite not selected), gate.sh:2564/2573
(§1.3: an LF in a hang.txt row), ktest_proc.sh:634 (FreeBSD procstat: the cwd row lost, a stray
missed; no host to prove it).

A premise to verify (counted A): ktest_proc.sh:412, the ps-backend process table (macOS, BSD):
safe only because ps, run under LC_ALL=C, escapes non-printable bytes in the args column (DK3).

LC_ALL review (R1_TABLE §3): the pin is an unguarded `export LC_ALL="C.UTF-8"` at source time. A
readonly LC_ALL can only meet it in a shell that made LC_ALL readonly before sourcing ktest.sh
(never under the runner: the wrapper is a fresh `bash -c`): a message, the source goes on, the
file runs in the readonly locale; under `set -e` the shell exits (proved). A missing C.UTF-8
(e.g. glibc 2.17) means a warning per bash and the C locale (no read bug, but loud character
failures). The other LC_ALL uses are prefixes on external tools (ps backend, gate --changed / hang
dump) and one `local` in gate's JSON decoder: messages / warnings only, no wrong result.

Side finding (not a locale bug, R1_TABLE §5, proved): the runner's capture loops read through a
here-string, and a here-string of 65537..65664 bytes hangs bash on Git-bash / Cygwin / MSYS2 — a
test whose captured output is 65536..65663 bytes hangs the runner there (a gate TIMEOUT). The B
fixes rewrite exactly those lines (DK1).

## 3. Stages (each its own commit; worker -> review -> commit -> next; no push unless asked)

Order: R2-T (ktests fixes + rows, one ktests commit, then the kbool bump — sequence the bump with
the core audit's kklass/kkore bumps), R3-T (the lint), R4 (close). kklass/kkore/kcl untouched.

### R2-T. ktests fixes

| Group | Sites | Fix (default proposal; options in §5) | Cost | readonly / rejected |
|---|---|---|---|---|
| T1 | runner:197 scan_capture, :128 find_last_counts_line | per DK1 (a): split the capture by word splitting, `local -; set -f; local IFS=$'\n'; local -a L=( ${output%$'\n'} )`, then loop over L (CR strip per line stays). Blank lines vanish, which the scans never look at. No read, no here-string (the 64K hang goes), no fd, no fork (proved form: repro/fixforms.sh) | per file attempt: less than today (no read(2) per byte from a pipe-backed here-string) | no locale touched |
| T2 | runner:162 print_output_without_counts, :1301 filter_output | per DK1 (a): `mapfile -t` into a local array (blank lines kept for the display), input a here-string when `${#output} < 16384` characters, else `< <(printf '%s\n' "$output")` (the herestring-64k guard: 16384 x 4 bytes < 64 KiB) | per file: less than today for small captures; one fork per display of a bigger one | none (mapfile has no locale); a capture holds no NUL, so mapfile's NUL rule changes nothing |
| T3 | timing_check.sh:388 tc_run | `mapfile -t` straight from `$TC_TMP/run.out` (the file is there; `$out` stays for the regex checks) — as core D2 (a) | none; also drops a here-string that a `--verbosity info` run can push into the 64K band | none |
| T4 | gate.sh:606 _kt_gate_chg_index | `mapfile -t` the grep output file, loop over it — as core D2 (a) | once per `--changed` | none |
| T5 | gate.sh:2564, 2573 _kt_gate_seg_hang | after the read, `c=${c%$'\n'}` — as core D3 (a) (locale-free, a no-op on 5.3) | per hang dump | none |
| T6 | ktest_proc.sh:634 kt_proc_cwd (FreeBSD) | `mapfile -t` the procstat rows (small), then `read -r _ _ l _ _ _ _ _ _ rest <<< "$row"` per row (default IFS trims a §1.3 LF) — as core D2 (a) | FreeBSD, cold | none |
| T7 | ktest_proc.sh:412 kt_proc_snapshot (ps backend) | per DK3 | per snapshot (ps backend) | per DK3 |
| T8 | ktest.sh:42, 43 (the pin) | as core D6 (a): `[[ ${LC_ALL@a} == *r* ]] \|\| export LC_ALL="C.UTF-8"` (and the same for LANG): no message and no `set -e` exit under a readonly LC_ALL, the same locale otherwise; a missing C.UTF-8 stays a documented limit (one line in ktests README's locale contract) | source time, one test | the point of it |

Tests: a new `ktests/tests/062_ReadLocale.sh` (or rows in 034 / 024 / 054 / 055 / 061 where they
fit); every Latin-1 row builds its bytes with `$'\xe9'` and runs under the pinned C.UTF-8:
- scan (T1): repro/runner_diag.sh's fixtures through kt_runner_execute_sequential and
  _threaded, the nested output to a file (as 034): 001 (Latin-1 line, then a file-scope
  `$(( 1 / 0 ))`) -> 4:3:1 with "source aborted (... division by 0", 002 the ASCII control, 003
  (a Latin-1 last line) -> a plain PASS; find_last_counts_line after a Latin-1 line;
- display (T2): filter_output of a passing file shows a `[WARN]` after a Latin-1 line;
  print_output_without_counts prints no `__COUNTS__` line glued under one;
- the 64K band (T1/T2): scan_capture and filter_output of a 65600-byte capture end, each run in a
  child bash under `"$KT_TIMEOUT" -k 2 20` (SKIP without timeout(1)); a ktests.sh run of a file
  printing 65500 bytes ends;
- timing_check (T3): a fixture suite whose case prints a Latin-1 line before a functional
  `[FAIL]` (and a timing `[FAIL]`) -> FUNC-FAIL, not TIMING-FAIL (near 055's fixtures);
- gate (T4, T5): `_kt_gate_chg_index` over a fake root with a Latin-1 `kk.uses` comment -> both
  units indexed (sourced gate.sh, as repro/runner_mech.sh (4)); the hang-row split of a Latin-1
  command line -> no LF (a seam or the statement through a small helper);
- kt_proc_cwd (T6): FreeBSD only (SKIP elsewhere): a sleeper in a directory `caf\xe9` next to
  another row -> the cwd is found (bash 5.3 on CI's FreeBSD rows: a guard, not a proof);
  2026-12-11 (CI run 48648936065, both FreeBSD rows): procstat prints NAME through libxo, which
  drops a NAME that is not valid UTF-8 whole (`--libxo=text,warn`: "invalid UTF-8 character:
  e9/3"; FreeBSD 15.1, every locale; the HEAD~ `while read` code also gave ""): a test
  assumption, not a regression. The row now wants "" exactly when procstat's cwd row has 9 fields
  (no NAME), else the path; plus a `caf\xc3\xa9` (UTF-8) sleeper whose cwd must come back whole.
  That one found a real bug (old and new code): libxo writes NAME in the locale's charset, so
  kt_proc_cwd's `LC_ALL=C procstat` gave `caf\xe9` for it (CJK / emoji -> `?`); now
  `LC_ALL=C.UTF-8 procstat` (bytes kept; a missing C.UTF-8 falls back to C, as before);
- the pin (T8): a child bash with `readonly LC_ALL=C.UTF-8` sources ktest.sh -> nothing on stderr;
  with `set -e` it reaches the next line.
Each Latin-1 row fails on the old code on Cygwin 5.2.21 (local) and on CI's 5.1/5.2 rows; the 64K
rows fail (timeout) on the old code on Git-bash and Cygwin — never run the old-code check on
MSYS2 (a hang there can outlive timeout), and after one on Git-bash run `strays_win.ps1 -All`
(R1's KILLed ktests.sh survived there as a Windows process that strays.sh does not see). Locally: the changed test files only, on Git-bash 5.3
and Cygwin 5.2; the full gate on CI.

Expected side effect: on 5.1/5.2 rows any existing test that already hides a fatal diagnostic
behind a Latin-1 line starts to FAIL (a real hidden failure, not a regression of the fix).

### R3-T. Guard (lint) — as core D7 (b), rule set per DK2

`ktests/tests/063_ReadLocaleLint.sh`, a copy of `kcl/tests/016_ReadLocale.sh` (rules P, L, N, Z, R,
A; stale ALLOW entries fail; the pattern checked on its own samples) plus the core's last-line
rule (a here-string read whose IFS lacks an LF is flagged unless on ALLOW). Scan root:
ktests `*.sh` and `tools/*.sh`. The last-line rule flags, all A with a reason for ALLOW: core 186,
runner 89 / 317, gate 832 / 1664 / 1673 / 1804 / 1815 / 1913 / 1936 / 1949 / 2564 / 2573 (after
T5: the strip), suitejob 279, timing_check 336. ALLOW size: about 60 function entries with the kcl
rules alone (ktests has many one-line /proc and own-file reads), about 40-45 with DK2 (b).

### R4. Close

Ledger entries, a status line here, the memory notes (bash-read-utf8-lead-lf: the ktests pass
closed; herestring-64k-hang: the runner site found and fixed), archive to
ktests/docs/dev/archive/read-audit/ (rule 2026-12-03).

## 4. CI, perf

- CI (16 rows): the 5.1 rows (alpine 5.1, ubuntu 22.04) and 5.2 rows (alpine 5.2, debian 13,
  ubuntu 24.04, cygwin) are where the Latin-1 rows fail on the old code; the 5.3 rows prove no
  change; the 64K rows matter on cygwin / git-bash / msys2. The gate runs `all` on CI (a ktests/
  change selects every suite anyway).
- Perf: T1/T2 change the per-file path of every suite. Word splitting and one mapfile replace a
  `read` per line from a pipe-backed here-string (a read(2) per byte), so the runner can only get
  faster; check it on a `perf` branch with the gate's per-cell duration_ms (cells.tsv) of the same
  suites, old ktests vs new, plus an informational micro row in 062 (scan of a 60 KB capture, old
  loop vs new; printed, not gated). Timings on CI only (laptop on battery).

## 5. Owner decisions

Taken in the core audit and reused here as they are (no new question):
- **as core D1 (a)**: fix every B site, the cosmetic ones included (T1-T6, T8);
- **as core D2 (a)**: mapfile for whole-file line loops (T3, T4, T6);
- **as core D3 (a)**: strip one trailing LF after a here-string read (T5);
- **as core D6 (a)**: a readonly guard only, a rejected LC_ALL stays a documented limit (T8);
- **as core D7 (b) + the last-line rule**: a lint copy per submodule (R3-T);
- core D4 / D5 / D8 have no ktests counterpart (no path splits needing it, no compgen loops, kcl
  docs already covered).

**Taken 2026-12-10 (owner: "DK1 a, DK2 b, DK3 a"):** DK1 (a), DK2 (b), DK3 (a).

New, because ktests differs:

**DK1 — the capture loops (T1, T2) and the 64 KiB here-string hang.** The core's D2 (mapfile)
read files; the runner reads a captured string, today through a here-string, which hangs on
Windows runtimes for a 65536..65663-byte capture.
(a) scans (197, 128) by word splitting under `set -f` (no fd, no fork, blank lines dropped — the
scans never use them); display (162, 1301) by mapfile from a here-string below 16384 characters,
from `< <(printf ...)` above. Example: a test printing `data: café` in Latin-1 and then dying of
`$(( 1 / 0 ))` is a FAIL on 5.2; a test printing 65.5 KB no longer hangs the run on Git-bash;
a failing file's blank lines still show; a 20 KB passing capture costs one fork for its display.
(b) mapfile from the here-string everywhere (core D2 to the letter): the Latin-1 example is
fixed, but the 65.5 KB test still hangs the runner on Git-bash / Cygwin / MSYS2, as today
(left to a separate ledger item).
(c) mapfile with the 16384 guard everywhere, scans included: results as (a), but a big capture
pays up to three forks (scan in the worker, display in the collector, a retry's scan) instead of
one. Recommended: (a).

**DK2 — the lint's rule set (R3-T).**
(a) kcl 016's rules only: every A site that is a plain read goes on ALLOW with its reason —
about 60 function entries (e.g. `_kt_strays_table`, "the /proc ppid / pgid / sid files
(numbers)"; `kt_runner_group_end`, "a nap: the value is dropped").
(b) as (a) plus two rules: F, a read redirected from a `/proc/` path (`{ read -r pp <
"$f/ppid"; }` passes without an entry), and V, a timed read whose only name is `_` (`read -r -t
0.1 -u "$fd" _`, a nap) — about 40-45 entries; a new `while read -r l < "$somefile"` of a
user file is still flagged. Recommended: (b) (the same strictness for any text a test can
produce, a shorter list to keep honest).

**DK3 — ktest_proc.sh:412, the ps-backend process table (macOS, FreeBSD, other non-/proc).**
Its rows end in the args column; it is safe only because ps under LC_ALL=C escapes non-printable
bytes (BSD/macOS ps: strvisx; procps: `?` — from memory of their sources, unverified). Not provable here (no such host; CI's rows there run
5.3, where bug 1 does not exist).
(a) keep it as is and add a CI probe row on the ps-backend rows: a child started with argv
`x caf\xe9` must show no byte >= 0x80 in `LC_ALL=C ps -o args=`, and kt_proc_snapshot must list
it and the process after it; fix only if the probe fails. Example: on macOS with brew bash 5.2 a
stray `bash -c 'sleep 600' caf\xe9` is found by strays because ps prints the byte escaped.
(b) fix now: mapfile the ps output, then one default-IFS `read` per row (a here-string per row:
about 200 per snapshot; cost measured on CI's macOS / FreeBSD rows). Example: the same stray is
found whatever a ps prints, at the price of a slower strays scan on BSD/macOS.
Recommended: (a).

## 6. Results

### R1 (2026-12-10)

R1_TABLE.md: 132 sites; A 123 / B 9 / C 0 / D 0. Proof: repro/runner_diag.sh (the false PASS,
runner:197), repro/runner_mech.sh (runner 1301 / 128 / 162, gate 606 / 2564), repro/fixforms.sh
(the fix forms), repro/lcall_pin.sh (item 3), repro/runner_herestring64k.sh (the side finding);
each fails on Cygwin 5.2.21 and passes on Git-bash 5.3.15 (the 64K hang: both). Strays after the
runs: one leftover, the Git-bash ktests.sh of the 64K probe's last row (alive on the Windows side
only), stopped by pid; then strays.sh (Git-bash, Cygwin) and strays_win.ps1 -All: none.

### R2-T + R3-T (2026-12-10, card KTESTS-R2T; private worktree, patch for the supervisor)

Patch: scratchpad kt/r2t.patch (ktests HEAD 2b4157e; 10 files, +957 -27; `git apply --check` clean).
- T1 runner kt_runner_scan_capture, kt_runner_find_last_counts_line: word splitting on LF under
  `local -; set -f` (DK1 a). T2 print_output_without_counts, filter_output: a new helper
  kt_runner_output_lines (mapfile -t; a here-string below 16384 characters, else `< <(printf)`).
- T3 timing_check tc_run: mapfile from run.out. T4 gate _kt_gate_chg_index: mapfile of the grep
  file. T5 gate: a new helper _kt_gate_hang_row (the read, then `c=${c%$'\n'}`), used at both
  rows. T6 ktest_proc: a new helper _kt_proc_procstat_cwd (mapfile, then one default-IFS read
  per row), called by kt_proc_cwd. T7 untouched (DK3 a), a probe row in 062.
- T8 ktest.sh: `[[ ${LC_ALL[@]@a} == *r* ]] || export LC_ALL="C.UTF-8"`, the same for LANG (not
  the bare `${LC_ALL@a}` of the table above: that one exits a `set -u` shell when LC_ALL is
  unset). Locale limits in docs/README.md "Locale" (ktests README.md has no locale section).
- Tests: 062_ReadLocale (21 rows: T1 seq/threaded, T1 counts, T2 x2, 64K x4, info perf, T3,
  T4, T5, T6 seam, T6 FreeBSD live, T7 probe, T8 x5 with `unset LC_ALL; declare -r LC_ALL; set
  -u`). 063_ReadLocaleLint: the kklass 156 port plus rules F (/proc reads) and V (timed naps into
  `_`); scan root: ktests *.sh and tools/*.sh outside tests/, docs/, templates/; 94 read sites
  (30 F, 3 V), 45 ALLOW + 10 EALLOW entries, 28 samples + 3 scope cases.
- Fail on the old code (a second worktree at HEAD with 062 copied in; T5/T6 seams added there
  with the HEAD bodies): Cygwin 5.2.21: every Latin-1 row fails (T1 3:3:0 green, counts "",
  [WARN] hidden, counts printed, T3 TIMING-FAIL, T4 "AA", T5 LF kept, T6 "" and an LF), the four
  64K rows time out, the four T8 rows print "readonly variable"; Git-bash 5.3.15: the Latin-1
  rows pass (no bug 1), the 64K rows time out, T8 fails. Each 64K hang on Git-bash left the
  nested ktests.sh alive on the Windows side (stopped by pid; the row now writes to a file, so
  a survivor cannot hold the test's pipe).
- Lint planted proof (scratch copy): a user-file read loop, a timed read into a name, a read
  from "$d/ppid" (not /proc), an IFS=: here-string read, an `if read <<<` and a removed ALLOW read
  are not flagged before and flagged after (main x5, E x2, stale ALLOW x1).
- Suite: Cygwin 5.2.21 all 63 files green in 8 parts (052 one timing flake, a cell over its 6 s
  under load, green on rerun). Git-bash 5.3.15: 1-50, 55, 58-63 green except 050's two LOCALAPPDATA
  / second-runtime rows (the same two fail on old code: the worktree sits under Git-bash's /tmp);
  051 and 054 do not fit 5 min alone under the other worker's load, 052 053 056 057 not run
  locally (CI). 045 needed kbool's tests/tests.sh and kkore/tests/tests.sh mirrored next to the
  worktree. No existing test started to fail on 5.2. ShellCheck (guard BASE list) clean.
- Side finding: gate's `kk.uses` regex (`(.*)$`) does not match a line holding an invalid UTF-8
  byte under C.UTF-8, so a Latin-1 comment drops that line's uses (not a read bug; real kcl files
  are UTF-8).

#### R2-T critic fixes (2026-12-11; critic verdict ACCEPT with M1, M2, N1-N5)

Patch rewritten: scratchpad kt/r2t.patch (10 files, +1045 -29; `git apply --check` clean).
- M1 (display regression, FreeBSD FIFO): kt_runner_output_lines no longer sends 16384+ character
  captures through `< <(printf)` (a read(2) per byte; a FIFO in TMPDIR on FreeBSD). A capture in
  the hang band (16384..65664 characters) is cut at LFs into pieces below 16384 characters, each
  fed as a here-string (`_hsg` style); a capture below or above the band goes in one here-string.
  Only a band capture with no LF in a 16383-character piece falls back to `< <(printf)`. A 72-case
  check (sizes around 16384 and 65536, ASCII / UTF-8 / Latin-1, with and without a trailing LF)
  gives the same lines as mapfile from a file: bad=0 on Git-bash 5.3.15 and Cygwin 5.2.21, no
  hang. 062 has new rows: filter and print at 80000 characters, and a single 20000-character line;
  print now checks the whole output.
- Correction to §4 "the runner can only get faster". That held for the scan, not for the display:
  before M1, print/filter of a 60 KB capture took about 2x as long as the old loop, and of a 1 MB
  capture about 6x as long (critic: 285-303 ms against 146-153 ms; 8.3-9 s against 1.4 s).
  After M1, Git-bash 5.3.15, best of 3, old runner against new:
  - 30 KB: scan 618 -> 37 ms (17x); filter error 303 -> 294 ms; filter info 589 -> 590 ms.
  - 60 KB: scan 1925 -> 75 ms (26x); filter error 653 -> 572 ms; filter info 1994 -> 1906 ms.
  So the scan is 6-29x faster (the critic's range across sizes), and the display is no slower.
  CI timings on a `perf` branch are still open (R4).
- M2 (rule F too wide): F now accepts only the kernel's own leaves (/proc/PID/(stat|ppid|pgid|sid|
  winpid|winexename|wchan), /proc/(uptime|mounts)). Bindings `V=WORD` / `for V in WORD` are seen
  on the line with double-quoted text blanked and a comment cut off. Any other assignment or
  declaration of V drops the binding. Each read on the line needs its own /proc redirect. The
  critic's eleven plants (two reads and one /proc redirect, a rebound variable, cwd/user file, a
  binding in a comment, in a string, /proc/PID/status, a nap on a data fd, `time read`, a read in
  backticks, a `-t` hidden in `$var`, /proc/PID/fd) are all flagged. The 063 samples cover them.
- N1: `time read` and a read in backticks are read sites. A read with an unquoted `$var` word
  counts as possibly timed. Rule V (timed naps into `_`) is gone: the three naps are on ALLOW
  with the reason.
- N2: 062 T6-FreeBSD and T7 poll for up to 5 s (0.1 s steps) instead of `sleep 0.5`.
- N3 (the side finding above, fixed): gate `_kt_gate_chg_index` tests only the `kk.uses` prefix
  and takes `${t#*kk.uses}`. New 062 row: a `kk.uses tpipe # v<E9>rifi<E9>` line keeps
  aa=[ tpipe ]. Old gate gives aa=[] on both Git-bash 5.3.15 and Cygwin 5.2.21; new gives
  aa=[ tpipe ] on both.
- N4: `_kt_gate_hang_row` splits by parameter expansion (no read; the rest after the second `|`
  is the command, `|` included). Its ALLOW / EALLOW entries are gone.
- N5: comment only (timing_check: run.out holds no NUL).
- 063 now: 93 read sites (29 kernel /proc reads), 48 ALLOW + 9 EALLOW entries, all in use; 41
  samples + 3 scope cases. 062: 26 rows.
- Runs: Git-bash 5.3.15: 062 (26/26), 063 (5/5), 010 011 019 022 024 034 037 054 055 061 green.
  Cygwin 5.2.21: the whole suite (63 files, 732 rows) in 7 parts, green. ShellCheck
  (guard BASE list) clean on the changed files.
