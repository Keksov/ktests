#!/usr/bin/env bash
# ReadLocaleLint — static check of ktests's own files for `read` calls that
# bash's UTF-8 `read` bugs can hit (the ktests read audit,
# docs/dev/read-audit/PLAN.md R3-T; a port of kklass/tests/156_ReadLocale.sh,
# itself a port of kcl/tests/016_ReadLocale.sh; CONTRIBUTING.md "Reading
# text"). ktest.sh pins LC_ALL=C.UTF-8, so every read below runs in UTF-8:
#   bug 1  bash 5.1 / 5.2: a lone UTF-8 lead byte and the delimiter after it
#          are taken as one character, so the line runs on into the next
#          (a `read` whose delimiter is LF or another printable byte). The
#          LAST line is hit too: with no next line the read runs to EOF,
#          returns 1, and keeps the LF in the value when IFS holds no LF —
#          every here-string ends in that LF (`<<<` adds it), and so does
#          `< <(printf '%s\n' ...)`;
#   bug 2  every bash: a timed read that times out inside a multibyte
#          character loses the bytes after its first.
#
# A `read` passes the main check when one of these holds:
#   P  an `LC_ALL=C` prefix on the read itself;
#   L  its function sets `local ... LC_ALL=C` on an earlier line (also
#      behind the readonly guard `if [[ ${LC_ALL[@]@a} != *r* ]];
#      then local LC_ALL=C; fi`);
#   N  it is untimed (no `-t`, also inside combined flags like `-rt`, no
#      array-expanded options, no unquoted `$var` word that could hold a
#      `-t`) and reads with `-d ''` or `-N` (neither is hit by bug 1);
#   Z  a `read -t 0` probe (it reads nothing);
#   R  it is the first line of an `if [[ ${LC_ALL[@]@a} == *r* ]]; then`
#      branch (only a readonly LC_ALL takes it);
#   F  each read of the line has its own input redirection, and every
#      redirection reads one of the /proc files whose text is the kernel's /
#      cygwin's own: /proc/PID/(stat|ppid|pgid|sid|winpid|winexename|wchan)
#      (PID: digits, self, a $variable, or the glob [0-9]*) or
#      /proc/(uptime|mounts) — numbers, a stat line ending in digits, a mount
#      table whose lines end in digits, a kernel symbol, a Windows path
#      printed as UTF-8. Not status, maps, cmdline, environ, fd/*, cwd/*
#      (user data). The path is literal, or $V / $V/LEAF where V was bound in
#      the same function by `for V in WORD` or `V=WORD` (seen on the line with
#      double-quoted text blanked and a comment cut off) to such a file / to
#      /proc/PID; any other assignment or declaration of V drops the binding
#      (an assignment by `read V` is not tracked);
#   A  its function is on the ALLOW list below, with the reason (the timed
#      naps on a pty master, whose value `_` is dropped, are there too: a
#      timed read into `_` from an fd that carries data would lose bytes).
# And the last-line rule (E): a read fed by a here-string or by
# `< <(printf ...)` on the same line is flagged unless P, L or N holds or its
# function is on the EALLOW list with the reason why its LAST field cannot
# end in a lone lead byte (or why the effect is harmless), when
#   * its IFS holds no LF — an `IFS=X` prefix without `\n` in X, or no
#     prefix in a function that assigned IFS on an earlier line (the LF is
#     kept in the value), or
#   * its rc is used — `if` / `while` / `until` / `elif` / `||` / `&&` on the
#     line (the read returns 1 at that last line, whatever IFS).
# A default-IFS read whose rc is not used passes E: a kept LF is trailing IFS
# whitespace and is trimmed.
# mapfile / readarray are never hit and are not checked; prefer them for
# whole-file and command-output line loops, and word splitting on LF under
# `local -; set -f` for a captured string (the runner's scans).
#
# Scanned: ktests's *.sh outside tests/, docs/, templates/ (the root files
# and tools/). Comment lines are skipped; the text of a double-quoted string
# is blanked first (a message saying "(read it ...)" is prose) unless it holds
# `$(` or a `read -OPTION` (generated code is checked); single-quoted strings
# (a `bash -c '...'` script) are kept and escaped characters are skipped while
# looking for the quotes. A `}` at the start of a line ends the function:
# reads after it are top-level (function ''). An ALLOW / EALLOW entry that no
# longer matches a flagged read fails too, so the lists stay honest. The
# patterns and the scanner are checked against sample lines and sample
# functions.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KTESTS_LIB_DIR="$SCRIPT_DIR/.."
source "$KTESTS_LIB_DIR/ktest.sh"

kt_test_init "ReadLocaleLint" "$SCRIPT_DIR" "$@"

ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# "FILE FUNCTION" -> the reason the reads there are safe without the C locale
# (the read audit's R1 table, docs/dev/read-audit/R1_TABLE.md)
MOUNTS="/proc/mounts in a loop whose redirection is on its done line (rule F sees one line): every line ends in the dump/pass digits; a non-ASCII mount path sits mid-line"
OWNER_MARK="the owner mark ktests wrote (one line: the source of the / mount, a device name or a Windows install path that cygwin prints as valid UTF-8): no lone lead byte before its LF"
TEST_PATHS="test file paths from kt_runner_find_tests: every line ends in an ASCII NNN_*.sh name"
GATE_MARK="DIR/.kt_gate, the gate's own marker (tag version pid ... numbers), default IFS"
GITMODULES="kbool's .gitmodules through sed: ASCII submodule paths"
FAILFAST="the gate's own FAILFAST line (cell I V (ver suite)): it ends in ')'"
WDPID="the gate's own watchdog pid file (a number)"
SEGPID="seg-N.pid, the gate's own PID ... SID line (numbers)"
NAP="a timed nap into _ on a fd of its own that nobody writes: a /dev/ptmx master (kt_proc_napfd on FreeBSD: a FIFO opened read-write with no writer), so no byte is ever read; the value is dropped"
US_REC="the gate's own US-joined compare records: the last field is a number, or empty after an ASCII suite name"
declare -A ALLOW=(
    ['ktest_core.sh kt_test_parse_counts']="a t:p:f counts string (digits)"
    ['ktest_fixtures.sh kt_fixture_owner_mark']="$MOUNTS"
    ['ktest_fixtures.sh kt_fixture_stale_dir']="$OWNER_MARK"
    ['ktest_fixtures.sh kt_fixture_teardown']="$NAP"
    ['ktest_proc.sh _kt_proc_lsof_cwd']="LC_ALL=C lsof -Fn of one cwd (macOS): lsof escapes non-printable name bytes and macOS names are valid UTF-8 (APFS/HFS+)"
    ['ktest_proc.sh _kt_proc_lsof_pipe']="LC_ALL=C lsof -F ftdn of one fd (macOS): the f/t/d fields are ASCII, a pipe's n is ->0x..., lsof escapes non-printable name bytes"
    ['ktest_proc.sh _kt_proc_pipeid']="LC_ALL=C fstat -p PID (FreeBSD): every row ends in the R/W column; CMD and MOUNT sit mid-row"
    ['ktest_proc.sh _kt_proc_procstat_cwd']="one procstat row per read (mapfile split the rows, T6): nothing to run on into; the default IFS trims a kept LF from NAME and the rc is not used"
    ['ktest_proc.sh _kt_proc_ps_try']="line 1 of LC_ALL=C ps -o KW= -p PID, default IFS (a kept LF is trimmed); only w[0], the pid, is used"
    ['ktest_proc.sh kt_proc_snapshot']="the ps backend's rows end in the args column, which ps under LC_ALL=C prints escaped (PLAN DK3 (a): kept as is, probed by tests/062 T7 on macOS/FreeBSD, a probe failure means fix it); the python3 os.getsid rows are PID SID digits"
    ['ktest_runner.sh _kt_sg_nap']="$NAP"
    ['ktest_runner.sh kt_runner_execute_tests']="$TEST_PATHS"
    ['ktest_runner.sh kt_runner_find_first_counts_in_file']="the threaded result file: line 1 is always the ASCII counts line, and the loop returns there"
    ['ktest_runner.sh kt_runner_group_end']="$NAP"
    ['ktest_runner.sh kt_runner_group_members']="/proc/PID/pgid (a number) and /proc/PID/stat (ends in digits): the stat path is \$__kt_f/stat after \${__kt_f%/pgid} rebinds __kt_f, which rule F does not follow"
    ['ktest_runner.sh kt_runner_group_watchdog']="the runner's FIFO / coproc pipe, which nobody writes: only EOF counts, the value is unused"
    ['ktest_runner.sh kt_runner_iso_begin']="$OWNER_MARK; and find's paths of kt_iso.* dirs, each ending in an ASCII kt_iso.<pid>[...] name"
    ['ktest_runner.sh kt_runner_iso_owner']="$MOUNTS"
    ['ktest_runner.sh kt_runner_parse_counts']="a __COUNTS__:t:p:f line built by the framework (ASCII)"
    ['ktest_runner.sh kt_runner_parse_selection']="-n 1,3-5: every part is checked by a digits regex after the split"
    ['ktests.sh ']="$TEST_PATHS"
    ['tools/forkstorm.sh ']="forkstorm's own state file: its tag and the storm pids (ASCII)"
    ['tools/gate.sh _kt_gate_chg_index']="a default-IFS split of one kk.uses remainder: a kept LF is trimmed as IFS whitespace and the rc is not used (the grep lines are a mapfile, T4)"
    ['tools/gate.sh _kt_gate_cmp_read']="a base cells.tsv line split at US: a kept LF can only follow the last column (reason), which compare never uses"
    ['tools/gate.sh _kt_gate_failfast_skip']="$FAILFAST"
    ['tools/gate.sh _kt_gate_readkv']="cells/NNN/result and seg-N.result, written by the gate (_kt_gate_put): values end in gate words, numbers, test file names (.sh) or ASCII path names"
    ['tools/gate.sh _kt_gate_rescue']="$SEGPID"
    ['tools/gate.sh _kt_gate_seg_attempt']="seg-N.susp, the gate's own IDX SECONDS line (numbers)"
    ['tools/gate.sh _kt_gate_seg_hang']="the watchdog pid file (a number), LC_ALL=C ps -o pid= -o wchan= (a pid and a kernel symbol), and line 1 of a runner result file (the ASCII counts line)"
    ['tools/gate.sh _kt_gate_seg_skip_rest']="$FAILFAST"
    ['tools/gate.sh _kt_gate_seg_tick']="$SEGPID"
    ['tools/gate.sh _kt_gate_seg_wd_check']="$WDPID"
    ['tools/gate.sh _kt_gate_seg_why']="the watchdog's request line (timeout I, nostart I, ...): gate words and numbers"
    ['tools/gate.sh _kt_gate_wd_killed']="seg-N.cur, the gate's own run IDX DEADLINE line"
    ['tools/gate.sh kt_gate_bashes']="KT_GATE_BASHES split at ';' (bash paths: a last path that keeps an LF fails the -f/-x check, a usage error), and /proc/mounts inside env -i bash -c (the C locale)"
    ['tools/gate.sh kt_gate_changed']="$GITMODULES"
    ['tools/gate.sh kt_gate_compare']="$US_REC"
    ['tools/gate.sh kt_gate_compare_base']="$GATE_MARK"
    ['tools/gate.sh kt_gate_json']="the flaky list split at '/' (test file names ending .sh) and $US_REC"
    ['tools/gate.sh kt_gate_repos']="$GITMODULES"
    ['tools/gate.sh kt_gate_rotate']="$GATE_MARK"
    ['tools/gate.sh kt_gate_watchdog']="the segment's own one-liners: seg-N.pid (numbers), .cur (run IDX DEADLINE), .susp (IDX SECONDS), .clog (a path ending in log.txt), .ack (timeout I, ...)"
    ['tools/strays.sh ']="$MOUNTS"
    ['tools/strays.sh _kt_strays_nap']="$NAP"
    ['tools/strays.sh _kt_strays_timeout_ms']="a timeout ... command line, default IFS (a kept LF is trimmed); only option words and the duration are used, each regex-checked"
    ['tools/suitejob.sh _kt_suitejob_leaders_left']="suitejob's own WINPID|LABEL|0/1 records, one per here-string (nothing to run on into); the suite label sits mid-record"
    ['tools/timing_check.sh ']="--storm 0,4,8, checked as N[,N...] before the split"
    ['tools/timing_check.sh tc_rx_signal']="the child's pid file (a number)"
    ['tools/timing_check.sh tc_rx_sweep']="the owner marker PID RUNTIME START, timing_check's own: digits last"
)

# rule E: "FILE FUNCTION" -> why the LAST field of its here-string / printf
# reads cannot end in a lone UTF-8 lead byte, or why a kept LF is harmless
declare -A EALLOW=(
    ['ktest_core.sh kt_test_parse_counts']="the last field is the failed count (digits)"
    ['ktest_runner.sh kt_runner_parse_counts']="the last field is the failed count (digits)"
    ['ktest_runner.sh kt_runner_parse_selection']="a last part that keeps an LF fails the digits regex: a warning, never a wrong selection"
    ['tools/gate.sh _kt_gate_cmp_read']="a kept LF can only follow the last column (reason), which compare never uses"
    ['tools/gate.sh kt_gate_bashes']="a last path that keeps an LF fails the -f/-x check: a usage error, never a wrong run"
    ['tools/gate.sh kt_gate_compare']="the last field is a number, or empty after an ASCII suite name"
    ['tools/gate.sh kt_gate_json']="the last flaky name ends in .sh; the last compare field is a number, or empty after an ASCII suite name"
    ['tools/suitejob.sh _kt_suitejob_leaders_left']="the last field is 0 or 1"
    ['tools/timing_check.sh ']="the last level is digits (checked as N[,N...] before the split)"
)

q="'"
# a NAME=VALUE prefix's VALUE: unquoted text, '...', "..." ($'..' = $ + '..')
VAL="([^[:space:]${q}\"]|${q}[^${q}]*${q}|\"[^\"]*\")*"
# the start of a `read` command: line start, a command separator, a quote or
# a backtick, and an optional keyword (then, do, else, ..., time), then optional NAME=VALUE
# prefixes (IFS=, LC_ALL=C); group 4 = the prefixes
RD_PAT="(^|[;&|({!)\"${q}\`])[[:space:]]*((then|do|else|elif|if|while|until|time)[[:space:]]+)?((([A-Z_]+=${VAL})[[:space:]]+)*)((builtin|command)[[:space:]]+)?read[[:space:]]"
# an IFS assignment: group 2 = its value
IFS_PAT="(^|[[:space:];(])IFS=(${VAL})([[:space:];]|$)"
# a read fed by a here-string or by printf through a process substitution
FEED_PAT="<<<|<[[:space:]]*<\([[:space:]]*(command[[:space:]]+)?printf[[:space:]]"
# the tokens blank() steps over: an escaped character, a single-quoted
# string, a double-quoted string (escapes honoured); the leftmost one wins
TOK_PAT='\\.|'"${q}[^${q}]*${q}"'|"([^"\\]|\\.)*"'
# a line whose read's rc is used (rule E)
RC_PAT='(^|[;&|({!)[:space:]])(if|while|until|elif)[[:space:]]|[|][|]|&&'
# rule F: an input redirection (not <<<, not <( ), group 1 = its target word
REDIR_PAT='(^|[^<0-9])[0-9]?<[[:space:]]*([^<([:space:];)&|][^[:space:];)&|]*)'
# rule F: the /proc files whose text is the kernel's own, a process dir
PROC_PID='([0-9]+|self|\$\{?([A-Za-z_][A-Za-z0-9_]*|[0-9]+|\$)\}?|\[0-9\]\*)'
PROC_LEAF='(stat|ppid|pgid|sid|winpid|winexename|wchan)'
PROC_FILE_RE="^/proc/(${PROC_PID}/${PROC_LEAF}|uptime|mounts)\$"
PROC_DIR_RE="^/proc/${PROC_PID}/?\$"
# rule F: the bindings of a line — `for NAME in WORD` (group 2, 3) and
# NAME=WORD (group 4, 5)
BIND_PAT='(^|[[:space:];(])(for[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]+in[[:space:]]+([^[:space:];]*)|([A-Za-z_][A-Za-z0-9_]*)=([^[:space:];]*))'
# a declaration: its plain NAME words drop a binding
DECL_PAT='(^|[[:space:];(])(local|declare|typeset|readonly|export)[[:space:]]+([^;]*)'
# a read command (counted per line for rule F)
READ_WORD="(^|[;&|({!)\"${q}\`[:space:]])read[[:space:]]"

# rd_kind LINE — R: "C" (prefix), "Z" (probe), "N" (untimed -d ''/-N), "" (none);
# LINE is blanked (a quoted "$x" is "", an unquoted $x stays)
rd_kind() {
    local l=$1
    R=''
    if [[ $l =~ (^|[[:space:]])LC_ALL=C[[:space:]]+([A-Z_]+=[^[:space:]]*[[:space:]]+)*((builtin|command)[[:space:]]+)?read[[:space:]] ]]; then R=C; return; fi
    if [[ $l =~ read[[:space:]]+(-[a-z]+[[:space:]]+)*-t[[:space:]]+0([[:space:]]|$) ]] && [[ ! $l =~ -t[[:space:]]+[^0[:space:]] ]]; then R=Z; return; fi
    # an unquoted $var word in the read could hold a -t: possibly timed
    [[ $l =~ read[[:space:]]([^\;\&\|]*[[:space:]])?\$ ]] && return
    if [[ ! $l =~ [[:space:]]-[a-zA-Z]*t && $l != *'[@]}"'* && $l != *':+-t'* ]]; then
        if [[ $l == *"-d ''"* || $l =~ [[:space:]]-N[[:space:]] ]]; then R=N; fi
    fi
}

# blank LINE — B: LINE with the text of every double-quoted string that holds
# neither `$(` nor a `read -OPTION` replaced by "" (prose in messages is not
# code); escaped characters and single-quoted strings are stepped over, so a
# quote inside them pairs with nothing
blank() {
    local l=$1 out='' m
    while [[ $l =~ $TOK_PAT ]]; do
        m=${BASH_REMATCH[0]}
        out+=${l%%"$m"*}
        if [[ $m != '"'* || $m == *'$('* || $m =~ (^|[^[:alnum:]_])read[[:space:]]+-[a-zA-Z] ]]; then
            out+=$m
        else
            out+='""'
        fi
        l=${l#*"$m"}
    done
    B=$out$l
}

# a line that pins the C locale for the rest of its function (rule L)
PIN_RE='(^|[[:space:]])local[[:space:]]([^#]*[[:space:]])?LC_ALL=C([[:space:];]|$)'
# the head of a readonly-only branch (rule R)
RO_IF='^[[:space:]]*if[[:space:]]+\[\[[[:space:]]+\$\{LC_ALL\[@\]@a\}[[:space:]]+==[[:space:]]+\*r\*[[:space:]]+\]\];[[:space:]]+then[[:space:]]*$'

# proc_bind LINE — updates PROCF / PROCD (" NAME " per variable bound to a
# /proc file / a /proc process dir) from LINE (blanked, its comment cut off):
# a binding to anything else, or a declaration, drops the name
proc_bind() {
    local l=$1 nm v w
    while [[ $l =~ $BIND_PAT ]]; do
        l=${l#*"${BASH_REMATCH[0]}"}
        if [[ -n ${BASH_REMATCH[3]} ]]; then nm=${BASH_REMATCH[3]} v=${BASH_REMATCH[4]}; else nm=${BASH_REMATCH[5]} v=${BASH_REMATCH[6]}; fi
        PROCF=${PROCF// $nm / } PROCD=${PROCD// $nm / }
        if [[ $v =~ $PROC_FILE_RE ]]; then PROCF+="$nm "
        elif [[ $v =~ $PROC_DIR_RE ]]; then PROCD+="$nm "; fi
    done
    l=$1
    if [[ $l =~ $DECL_PAT ]]; then
        local -; set -f
        for w in ${BASH_REMATCH[3]}; do
            [[ $w =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && PROCF=${PROCF// $w / } PROCD=${PROCD// $w / }
        done
    fi
    return 0
}

# rd_proc RAW BLANKED — rule F: rc 0 when every read on the line has its own
# input redirection and each one reads a kernel /proc file (literal, $V of a
# PROCF name, $V/LEAF of a PROCD name). RAW is the line as written (quoted
# paths), BLANKED counts the reads.
rd_proc() {
    local l=$1 b=$2 t n=0 nr=0
    while [[ $b =~ $READ_WORD ]]; do b=${b#*"${BASH_REMATCH[0]}"}; nr=$(( nr + 1 )); done
    while [[ $l =~ $REDIR_PAT ]]; do
        t=${BASH_REMATCH[2]}
        l=${l#*"${BASH_REMATCH[0]}"}
        n=$(( n + 1 ))
        t=${t//\"/}
        [[ $t =~ $PROC_FILE_RE ]] && continue
        if [[ $t =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]] && [[ $PROCF == *" ${BASH_REMATCH[1]} "* ]]; then continue; fi
        if [[ $t =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?/${PROC_LEAF}$ ]] && [[ $PROCD == *" ${BASH_REMATCH[1]} "* ]]; then continue; fi
        return 1
    done
    (( n > 0 && n >= nr ))
}

# scan_lines REL — scans the array L (the lines of REL). FLAG / EFLAG:
# "REL fn" -> the first flagged line (main check / rule E); NSITE, NESITE
# count the read sites and the here-string / printf-fed ones; NF the reads
# passed by rule F.
declare -A FLAG=() EFLAG=()
NSITE=0 NESITE=0 NF=0
scan_lines() {
    local rel=$1 line raw n=0 fn='' pinned=0 rog=-9 fifs=0 blk v lacks
    PROCF=' ' PROCD=' '
    for line in "${L[@]}"; do
        n=$(( n + 1 ))
        if [[ $line =~ ^([A-Za-z_][A-Za-z0-9_.:-]*)\(\)[[:space:]]*\{ ]]; then
            fn=${BASH_REMATCH[1]} pinned=0 fifs=0 PROCF=' ' PROCD=' '
        elif [[ $line == '}'* ]]; then
            fn='' pinned=0 fifs=0 PROCF=' ' PROCD=' '   # the function ended: what follows is top level
            continue
        fi
        [[ $line =~ ^[[:space:]]*# ]] && continue
        raw=$line
        blank "$line"; line=$B
        [[ $line =~ $PIN_RE ]] && pinned=1
        [[ $line =~ $RO_IF ]] && rog=$n
        proc_bind "${line%%[[:space:]]#*}"
        if ! [[ $line =~ $RD_PAT ]]; then
            # an IFS assignment that is not a read's prefix sets the function's IFS
            if [[ $line =~ $IFS_PAT ]]; then
                if [[ ${BASH_REMATCH[2]} == *'\n'* ]]; then fifs=0; else fifs=1; fi
            fi
            continue
        fi
        blk=${BASH_REMATCH[4]}
        NSITE=$(( NSITE + 1 ))
        rd_kind "$line"
        if [[ $line =~ $FEED_PAT ]]; then
            NESITE=$(( NESITE + 1 ))
            if [[ $R != C && $R != N ]] && (( ! pinned )); then
                lacks=$fifs
                if [[ " $blk" =~ $IFS_PAT ]]; then
                    v=${BASH_REMATCH[2]}
                    if [[ $v == *'\n'* ]]; then lacks=0; else lacks=1; fi
                fi
                [[ $line =~ $RC_PAT ]] && lacks=1
                if (( lacks )); then
                    [[ -n ${EFLAG["$rel $fn"]+x} ]] || EFLAG["$rel $fn"]="$rel:$n: ${line#"${line%%[![:space:]]*}"}"
                fi
            fi
        elif [[ -z $R ]] && (( ! pinned )); then
            if rd_proc "$raw" "$line"; then R=F; NF=$(( NF + 1 )); fi
        fi
        [[ -n $R ]] && continue
        (( pinned )) && continue
        (( rog == n - 1 )) && continue
        [[ -n ${FLAG["$rel $fn"]+x} ]] || FLAG["$rel $fn"]="$rel:$n: ${line#"${line%%[![:space:]]*}"}"
    done
}

scan() {
    local f
    while IFS= read -r -d '' f; do
        L=()
        mapfile -t L < "$f"
        scan_lines "${f#"$ROOT"/}"
    done < <(find "$ROOT" \( -path "$ROOT/tests" -o -path "$ROOT/docs" -o -path "$ROOT/templates" \
                 -o -path "$ROOT/.git" \) -prune -o -name '*.sh' -type f -print0 | LC_ALL=C sort -z)
}

kt_test_start "the read pattern matches its samples and skips prose"
bad=''
for s in 'IFS= read -r x' '    while IFS= read -r -d "$d" -u 3 l || :; do' 'if ! IFS= read -r -N 1 c; then' \
         '{ read -r a < f; } 2>/dev/null' 'x=1; read -r y' 'LC_ALL=C IFS= read -r -u 0 l' \
         "    IFS=' ' read -r t r < f" "IFS=\$'\\x1f' read -r -a A <<<\"\$s\"" \
         "else IFS=: read -r a b < <(printf x)" '    while (( n++ < 40 )) && IFS= read -r l; do' \
         'case $k in a) IFS= read -r ans ;; esac' 'builtin read -r l < f' '    command read -r l < f' \
         'eval "IFS=: read -r $vars <<< \$1"' "printf '%s\"' x; IFS= read -r l < f; echo \"y\"" \
         "out=\"\$(\"\$u\" -c 'r=none; while read -r a b c; do :; done < /proc/mounts')\""; do
    blank "$s"
    [[ $B =~ $RD_PAT ]] || bad+=" [must match: $s]"
done
for s in 'kt_test_log "gawk would read stdin"' 'mapfile -t a < f' 'x_read -r' \
         '        echo "Error: a body binds no fields (read it with \$this.F, or \"x\")" >&2' \
         "kt_test_log \"the file can't be read\"; x=1"; do
    blank "$s"
    if [[ $B =~ $RD_PAT ]]; then bad+=" [must not match: $s]"; fi
done
rd_kind 'LC_ALL=C IFS= read -r -t 1 -u 0 l'; [[ $R == C ]] || bad+=" [prefix not seen]"
rd_kind 'read -t 0 -u 3 || break'; [[ $R == Z ]] || bad+=" [probe not seen]"
rd_kind "IFS= read -r -d '' -n 9 -t 2 -u 3 v"; [[ -z $R ]] || bad+=" [a timed -d '' taken as safe]"
rd_kind "IFS= read -r -d '' v < f"; [[ $R == N ]] || bad+=" [an untimed -d '' not seen]"
rd_kind 'IFS= read -r "${to[@]}" -u 0 l'; [[ -z $R ]] || bad+=" [array options taken as untimed]"
rd_kind "IFS= read -rt 2 -d '' v"; [[ -z $R ]] || bad+=" [a combined -rt with -d '' taken as untimed]"
rd_kind 'LC_ALL=C command read -r l'; [[ $R == C ]] || bad+=" [prefix on command read not seen]"
s='            if [[ ${LC_ALL[@]@a} == *r* ]]; then'; [[ $s =~ $RO_IF ]] || bad+=" [the readonly branch head not seen]"
for s in '    local LC_ALL=C' '    local IFS= x LC_ALL=C' '    if [[ ${LC_ALL[@]@a} != *r* ]]; then local LC_ALL=C; fi'; do
    [[ $s =~ $PIN_RE ]] || bad+=" [a pin not seen: $s]"
done
for s in '    local LC_ALL=C.UTF-8' '    local LC_ALL=$1' '    LC_ALL=C' '    local LC_ALL=Cx'; do
    if [[ $s =~ $PIN_RE ]]; then bad+=" [taken as a pin: $s]"; fi
done
# rule F samples (as in a function that bound f, d to /proc dirs, g to a file)
PROCD=' f d ' PROCF=' g '
for s in '{ read -r up _ < /proc/uptime; } 2>/dev/null' '{ read -r REPLY < "/proc/$1/ppid"; } 2>/dev/null' \
         '{ read -r pp < "$f/ppid"; read -r pg < "$f/pgid"; } 2>/dev/null' '{ read -r x < "$g"; } 2>/dev/null' \
         'while read -r a b c; do [[ "$b" == / ]] && break; done < /proc/mounts' '{ read -r w < "/proc/$$/winpid"; }' \
         '{ IFS= read -r l < "${d}/stat"; }' '{ read -r x < /proc/self/stat; }'; do
    blank "$s"; rd_proc "$s" "$B" || bad+=" [a /proc read not seen: $s]"
done
for s in '{ read -r mark < "$d/.kt_owner"; } 2>/dev/null' '{ read -r pp < "$f/ppid"; read -r x < "$h"; }' \
         'read -r l' 'read -r l <<< "$x"' 'read -r l < <(cat /proc/mounts)' '{ read -r a < "$fx/stat"; }' \
         '{ read -r up _ < /proc/uptime; read -r user_line; }' '{ read -r n < "/proc/$1/cwd/notes.txt"; }' \
         'while IFS=: read -r k v < "/proc/$1/status"; do :; done' '{ read -r l < "/proc/self/fd/$1"; }' \
         '{ read -r l < "$f/cmdline"; }' '{ read -r l < "$g/stat"; }' '{ read -r l < "$f"; }'; do
    blank "$s"
    if rd_proc "$s" "$B"; then bad+=" [taken as a /proc read: $s]"; fi
done
PROCD=' ' PROCF=' '
proc_bind '    for f in /proc/[0-9]*; do'; proc_bind '    for g in /proc/[0-9]*/pgid; do'; proc_bind '  d=/proc/self'
[[ $PROCD == ' f d ' && $PROCF == ' g ' ]] || bad+=" [bindings not seen: dirs [$PROCD] files [$PROCF]]"
proc_bind '    f="$1"'; proc_bind '    local d'; proc_bind '    for g in "$x"/*; do'
[[ $PROCD == ' ' && $PROCF == ' ' ]] || bad+=" [bindings not dropped: dirs [$PROCD] files [$PROCF]]"
proc_bind '    f=$1/proc/1'; proc_bind '    x=/proc/1/status'; proc_bind '    y=/proc/1/fd/0'
[[ $PROCD == ' ' && $PROCF == ' ' ]] || bad+=" [taken as /proc bindings: dirs [$PROCD] files [$PROCF]]"
# a possibly timed read: an unquoted $var word
blank 'IFS= read -r $topts -d '"''"' v < "$1"'; rd_kind "$B"; [[ -z $R ]] || bad+=" [an unquoted \$var option taken as untimed]"
if [[ -z $bad ]]; then kt_test_pass "samples ok"; else kt_test_fail "${bad# }"; fi

kt_test_start "the scanner on sample functions: the main check and the last-line rule (E)"
# each sample: a function f<N> with one read; want "main E" (1 = flagged)
declare -a SMP=(
    "1 1|IFS=: read -r a b <<< \"\$x\""
    "1 1|IFS= read -r x <<< \"\$v\""
    "1 1|IFS= read -r x < <(printf '%s\\n' \"\$v\")"
    "1 1|IFS=\$'\\x1f' read -r -a A <<<\"\${1#*:}\""
    "1 0|read -r a b <<< \"\$x\""
    "1 0|IFS=\$' \\t\\n' read -r a <<< \"\$x\""
    "1 0|IFS= read -r x < \"\$f\""
    "1 0|IFS=: read -r a b < <(compgen -A function)"
    "0 0|LC_ALL=C IFS=: read -r a b <<< \"\$x\""
    "0 0|IFS= read -r -d '' x <<< \"\$v\""
    "1 1|local i=0 IFS=/|read -r -a d <<< \"\$p\""
    "1 0|local IFS=\$'\\n'|read -r -a d <<< \"\$p\""
    "0 0|local LC_ALL=C|IFS=: read -r a b <<< \"\$x\""
    "0 0|echo \"Error: x (read it with \\\$this.F)\" >&2"
    "1 1|if read -r a <<< \"\$x\"; then :; fi"
    "1 1|read -r a <<< \"\$x\" && :"
    "1 0|IFS= read -rt 2 -d '' v"
    "1 0|case \$k in a) IFS= read -r ans ;; esac"
    "1 0|command read -r l < \"\$f\""
    "1 1|eval \"IFS=: read -r \$v <<< \\\$1\""
    "1 0|printf '%s\"' x; IFS= read -r l < f; echo \"y\""
    "0 0|kt_test_log \"the file can't be read\"; x=1"
    "0 0|{ read -r up _ < /proc/uptime; } 2>/dev/null"
    "0 0|for f in /proc/[0-9]*; do|{ read -r pp < \"\$f/ppid\"; } 2>/dev/null"
    "1 0|{ read -r pp < \"\$f/ppid\"; } 2>/dev/null"
    "1 0|read -t 0.3 -u 3 _"
    "1 0|read -t 0.3 -u 3 line"
    "0 0|for g in /proc/[0-9]*/pgid; do|{ read -r x < \"\$g\"; } 2>/dev/null"
    "0 0|for f in /proc/[0-9]*; do|{ read -r pp < \"\$f/ppid\"; read -r pg < \"\$f/pgid\"; } 2>/dev/null"
    "1 0|{ read -r up _ < /proc/uptime; read -r user_line; } 2>/dev/null"
    "1 0|local f=/proc/self/stat|f=\"\$1\"|{ read -r line < \"\$f\"; } 2>/dev/null"
    "1 0|{ read -r note < \"/proc/\$1/cwd/notes.txt\"; } 2>/dev/null"
    "1 0|local f   # f=/proc/self/stat|{ read -r line < \"\$f\"; } 2>/dev/null"
    "1 0|echo \"hint: x=/proc/1/stat\" \"\$1\"|local x=\"\$2\"|{ read -r line < \"\$x\"; } 2>/dev/null"
    "1 0|while IFS=: read -r k v < \"/proc/\$1/status\"; do :; done"
    "1 0|read -r -t 1 -u \"\$1\" _"
    "1 0|time read -r l < \"\$1\""
    "1 0|x=\`read -r l < \"\$1\"; echo \"\$l\"\`"
    "1 0|local topts=\"-t 1\"|IFS= read -r \$topts -d '' v < \"\$1\""
    "1 0|{ read -r l < \"/proc/self/fd/\$1\"; } 2>/dev/null"
    "1 1|IFS='|' read -r a b <<< \"\$(cat /proc/x)\""
)
FLAG=() EFLAG=() bad='' i=0
for s in "${SMP[@]}"; do
    i=$(( i + 1 ))
    want=${s%%|*} body=${s#*|}
    L=("f$i() {")
    while [[ $body == *'|'* && $body != "IFS='|'"* ]]; do L+=("    ${body%%|*}"); body=${body#*|}; done
    L+=("    $body" "}")
    scan_lines "sample$i"
    got="$([[ -n ${FLAG["sample$i f$i"]+x} ]] && echo 1 || echo 0) $([[ -n ${EFLAG["sample$i f$i"]+x} ]] && echo 1 || echo 0)"
    [[ $got == "$want" ]] || bad+=" [sample $i '${s#*|}': want $want, got $got]"
done
# a `}` line ends the function: a read after it is top level (function ''),
# not pinned by the function's local LC_ALL=C nor filed under its name
FLAG=()
L=("g1() {" "    local LC_ALL=C" "    IFS= read -r a < f" "}" "IFS= read -r top < g")
scan_lines scope1
[[ -n ${FLAG["scope1 "]+x} && -z ${FLAG["scope1 g1"]+x} ]] || bad+=" [a top-level read after a pinned function: flagged=[${!FLAG[*]}]]"
FLAG=()
L=("g2() {" "    :" "}" "while IFS= read -r top; do :; done < g")
scan_lines scope2
[[ -n ${FLAG["scope2 "]+x} && -z ${FLAG["scope2 g2"]+x} ]] || bad+=" [a top-level read filed under the function before it: flagged=[${!FLAG[*]}]]"
# a /proc variable of one function does not carry into the next
FLAG=()
L=("g3() {" "    for f in /proc/[0-9]*; do :; done" "}" "g4() {" "    { read -r x < \"\$f/ppid\"; } 2>/dev/null" "}")
scan_lines scope3
[[ -n ${FLAG["scope3 g4"]+x} ]] || bad+=" [a /proc variable carried into the next function: flagged=[${!FLAG[*]}]]"
if [[ -z $bad ]]; then kt_test_pass "${#SMP[@]} samples + 3 scope cases ok"; else kt_test_fail "${bad# }"; fi
FLAG=() EFLAG=() NSITE=0 NESITE=0 NF=0

scan

kt_test_start "every read in ktests is in the C locale, untimed -d ''/-N, a probe, a kernel /proc read, or on ALLOW with a reason"
out=''
for k in "${!FLAG[@]}"; do
    [[ -n ${ALLOW[$k]+x} ]] || out+="[$k] ${FLAG[$k]}"$'\n'
done
if (( NSITE == 0 )); then
    kt_test_fail "no read site found: the scan root or the pattern is broken"
elif [[ -z $out ]]; then
    kt_test_pass "$NSITE read sites ($NF kernel /proc reads), ${#FLAG[@]} functions on ALLOW"
else
    kt_test_fail "not in the C locale and not on ALLOW (fix it, or add 'FILE FUNCTION' with the reason):"$'\n'"$(printf '%s' "$out" | LC_ALL=C sort)"
fi

kt_test_start "E: every here-string / printf-fed read whose IFS holds no LF or whose rc is used is on EALLOW with a reason"
out=''
for k in "${!EFLAG[@]}"; do
    [[ -n ${EALLOW[$k]+x} ]] || out+="[$k] ${EFLAG[$k]}"$'\n'
done
if [[ -z $out ]]; then
    kt_test_pass "$NESITE here-string / printf-fed reads, ${#EFLAG[@]} functions on EALLOW"
else
    kt_test_fail "on bash 5.1/5.2 a here-string or printf-fed read whose value ends in a lone lead byte returns 1 and, when IFS holds no LF, keeps the LF (use word splitting under set -f, the default IFS without using the rc, mapfile, an LC_ALL=C prefix, or add 'FILE FUNCTION' to EALLOW with the reason):"$'\n'"$(printf '%s' "$out" | LC_ALL=C sort)"
fi

kt_test_start "every ALLOW and EALLOW entry still matches a flagged read (no stale entries)"
out=''
for k in "${!ALLOW[@]}"; do
    [[ -n ${FLAG[$k]+x} ]] || out+="ALLOW $k"$'\n'
done
for k in "${!EALLOW[@]}"; do
    [[ -n ${EFLAG[$k]+x} ]] || out+="EALLOW $k"$'\n'
done
if [[ -z $out ]]; then
    kt_test_pass "${#ALLOW[@]} ALLOW + ${#EALLOW[@]} EALLOW entries, all in use"
else
    kt_test_fail "stale entries (the read moved, was fixed or the function renamed):"$'\n'"$(printf '%s' "$out" | LC_ALL=C sort)"
fi

kt_test_log "063_ReadLocaleLint.sh completed"
