#!/usr/bin/env bash
# ReadLocale (ktests read audit R2-T, docs/dev/read-audit/PLAN.md §3).
#
# bash 5.1/5.2 in a UTF-8 locale (the corpus pins C.UTF-8) take a lone UTF-8
# lead byte — a Latin-1 `é` (0xE9) — and the LF after it as one character, so
# a `read` runs on into the next line; at the LAST line it returns 1 and keeps
# the LF when IFS holds no LF. ktests read captured test output that way:
#   T1  kt_runner_scan_capture: a bash fatal diagnostic printed right after a
#       Latin-1 line was missed and the file PASSed with a lower total (the
#       one false PASS); kt_runner_find_last_counts_line missed a counts line;
#   T2  kt_runner_filter_output hid a passing file's [WARN] line after one;
#       kt_runner_print_output_without_counts printed a `__COUNTS__` line;
#   T3  timing_check.sh hid a [FAIL] line: FUNC-FAIL reported as TIMING-FAIL;
#   T4  gate.sh --changed lost a kcl unit after a Latin-1 `kk.uses` comment;
#   T5  gate.sh hang dump: a Latin-1 command line kept an LF in its row;
#   T6  kt_proc_cwd (FreeBSD procstat): the cwd row swallowed by the row
#       before it, or an LF and the next row glued to it;
#   T7  kt_proc_snapshot, ps backend (macOS, FreeBSD): safe only while ps
#       under LC_ALL=C escapes non-printable bytes — a probe (macOS / FreeBSD
#       only, SKIP elsewhere); a failure there means "fix T7";
#   T8  the C.UTF-8 pin (ktest.sh): under a readonly LC_ALL it printed
#       "readonly variable" and exited a `set -e` shell.
# The capture loops read through a here-string, and a here-string of
# 65537..65664 bytes hangs bash on Git-bash / MSYS2 / Cygwin: a test printing
# about 65.5 KB hung the runner (the 64K rows, each in a child under timeout).
#
# Every Latin-1 byte is built with $'\xe9'. The Latin-1 rows FAIL on the old
# code on bash 5.1/5.2 (they pass there on 5.3, where bug 1 does not exist);
# the 64K rows FAIL (timeout) on the old code on the cygwin runtimes.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KTESTS_LIB_DIR="$SCRIPT_DIR/.."
source "$KTESTS_LIB_DIR/ktest.sh"

kt_test_init "ReadLocale" "$SCRIPT_DIR" "$@"

TMP="$(kt_fixture_tmpdir)"
LIB="$(cd "$KTESTS_LIB_DIR" && pwd)"
L=$'\xe9'
FX="$TMP/fx"
mkdir -p "$FX"

# ---- T1: the scan, through both execution paths ----------------------------
# kt062_diag_fixture NAME LINE — LINE is printed right before a file-scope
# `$(( 1 / 0 ))` (no open test: only the diagnostic shows the abort)
kt062_diag_fixture() {
    {
        printf '%s\n' 'kt_test_init "RaFx" "$(dirname "$0")"' \
            'kt_test_start "one"; kt_test_pass "one"'
        printf 'echo "data: %s"\n' "$2"
        printf '%s\n' 'echo "$(( 1 / 0 ))"' \
            'kt_test_start "two"; kt_test_pass "two"' \
            'kt_test_start "three"; kt_test_pass "three"'
    } > "$FX/$1.sh"
}
kt062_diag_fixture 001_LatinDiag "caf$L"
kt062_diag_fixture 002_AsciiDiag "cafe"
# the Latin-1 line is the file's LAST output (it meets the END marker line)
printf '%s\n' 'kt_test_init "RaFx" "$(dirname "$0")"' 'kt_test_start "one"; kt_test_pass "one"' \
    "echo \"data: caf$L\"" > "$FX/003_LatinLast.sh"

# kt062_run MODE FILE... — the nested runner with THIS file's counters saved
# (as 034); R_COUNTS t:p:f, R_FILES (sorted failed basenames), R_OUT (its output)
KT062_N=0
kt062_run() {
    local mode="$1"; shift
    local st=$TESTS_TOTAL sp=$TESTS_PASSED sf=$TESTS_FAILED sv="$VERBOSITY"
    TESTS_TOTAL=0; TESTS_PASSED=0; TESTS_FAILED=0; FAILED_TEST_FILES=()
    KT062_N=$(( KT062_N + 1 ))
    R_OUT="$TMP/run.$KT062_N.out"
    VERBOSITY=error
    TMPDIR="$TMP" WORKERS=4 "kt_runner_execute_$mode" "$@" > "$R_OUT" 2>&1
    VERBOSITY="$sv"
    R_COUNTS="$TESTS_TOTAL:$TESTS_PASSED:$TESTS_FAILED"
    R_FILES=""
    if (( ${#FAILED_TEST_FILES[@]} > 0 )); then
        R_FILES="$(printf '%s\n' "${FAILED_TEST_FILES[@]}" | sort | tr '\n' ' ')"
        R_FILES="${R_FILES% }"
    fi
    TESTS_TOTAL=$st; TESTS_PASSED=$sp; TESTS_FAILED=$sf
}

for mode in sequential threaded; do
    kt_test_start "T1 $mode: a Latin-1 line, then a file-scope \$(( 1 / 0 )) -> FAILED 4:3:1 'source aborted (... division by 0'; the ASCII control alike; a Latin-1 last line a plain PASS"
    kt062_run "$mode" "$FX/001_LatinDiag.sh"
    c1="$R_COUNTS" f1="$R_FILES"
    cause="$(grep -a -F '[FAIL] 001_LatinDiag.sh: source aborted (' "$R_OUT" | grep -a -F 'division by 0')"
    kt062_run "$mode" "$FX/001_LatinDiag.sh" "$FX/002_AsciiDiag.sh" "$FX/003_LatinLast.sh"
    if [[ "$c1" == 4:3:1 && "$f1" == 001_LatinDiag.sh && -n "$cause" \
          && "$R_COUNTS" == 9:7:2 && "$R_FILES" == "001_LatinDiag.sh 002_AsciiDiag.sh" ]]; then
        kt_test_pass "$mode: 001 alone $c1, all three $R_COUNTS failed [$R_FILES]"
    else
        kt_test_fail "$mode: 001 alone $c1 failed [$f1] cause=[$(printf '%q' "$cause")] (want 4:3:1, the cause line); all three $R_COUNTS failed [$R_FILES] (want 9:7:2, 001 002)"
    fi
done

kt_test_start "T1: kt_runner_find_last_counts_line finds the counts line right after a Latin-1 line"
c="$(kt_runner_find_last_counts_line "data: caf$L"$'\n'"__COUNTS__:9:9:0"$'\n'"tail caf$L")"
if [[ "$c" == "__COUNTS__:9:9:0" ]]; then kt_test_pass "$c"; else kt_test_fail "got $(printf '%q' "$c")"; fi

# ---- T2: the display --------------------------------------------------------
kt_test_start "T2: kt_runner_filter_output shows a passing file's [WARN] line after a Latin-1 line (error verbosity)"
sv="$VERBOSITY"; VERBOSITY=error
shown="$(kt_runner_filter_output "[PASS] one"$'\n'"data: caf$L"$'\n'"[WARN] fixture dir left behind"$'\n'"__COUNTS__:1:1:0" "__COUNTS__:1:1:0" 0)"
VERBOSITY="$sv"
if [[ "$shown" == "[WARN] fixture dir left behind" || "$shown" == *$'\n'"[WARN] fixture dir left behind" ]]; then
    kt_test_pass "the [WARN] line is shown"
else
    kt_test_fail "shown: $(printf '%q' "$shown")"
fi

kt_test_start "T2: kt_runner_print_output_without_counts drops a counts line under a Latin-1 line and keeps blank lines"
p="$(kt_runner_print_output_without_counts "nested: caf$L"$'\n'"__COUNTS__:2:2:0"$'\n\n'"after"$'\n'"__COUNTS__:2:2:0")"
if [[ "$p" == "nested: caf$L"$'\n\n'"after" ]]; then
    kt_test_pass "counts lines dropped, the blank line kept"
else
    kt_test_fail "printed: $(printf '%q' "$p") (want $(printf '%q' "nested: caf$L"$'\n\n'"after"))"
fi

# ---- T1/T2: the 64 KiB here-string band --------------------------------------
# kt062_band FUNC SIZE SHAPE — a child bash builds a capture of SIZE bytes (no
# trailing LF; the old loops fed it as a here-string of SIZE+1 bytes) and runs
# FUNC on it under timeout; RC (124/137 = it hung) and OUT (what the child
# printed). SHAPE lines: 70-byte lines; single: one line of SIZE-38 bytes (no
# LF in the helper's first 16383-byte piece). The last two lines are always
# "[WARN] the last line" and "__COUNTS__:1:1:0". print checks the WHOLE output
# ("same LAST" or "diff ..."). The output goes to a file, not a pipe: on
# Git-bash a child that timeout KILLed can live on as a Windows process and
# hold a pipe open.
cat > "$TMP/band.sh" <<'EOF'
source "$1/ktest.sh"
size=$3
tail=$'\n'"[WARN] the last line"$'\n'"__COUNTS__:1:1:0"
if [[ $4 == single ]]; then
    printf -v s '%*s' $(( size - ${#tail} )) ''
    s="${s// /x}$tail"
else
    line="data 0123456789012345678901234567890123456789012345678901234567890123"
    s=""
    while (( ${#s} + ${#line} + 1 < size - 40 )); do s+="$line"$'\n'; done
    s+="${tail#$'\n'}"
    while (( ${#s} < size )); do s="x$s"; done
fi
(( ${#s} == size )) || { echo "bad size ${#s}"; exit 3; }
case $2 in
    scan) kt_runner_scan_capture "$s" "" && printf "%s" "$_kt_scan_counts" ;;
    filter) VERBOSITY=error; kt_runner_filter_output "$s" "__COUNTS__:1:1:0" 0 ;;
    print)
        got="$(kt_runner_print_output_without_counts "$s"; echo .)"
        want="${s%$'\n'__COUNTS__:1:1:0}"$'\n'.
        if [[ "$got" == "$want" ]]; then
            got="${got%$'\n'.}"; printf 'same %s' "${got##*$'\n'}"
        else
            printf 'diff: %d bytes, want %d' "${#got}" "${#want}"
        fi ;;
esac
EOF
kt062_band() {
    "$KT_TIMEOUT" -k 2 20 "$BASH" "$TMP/band.sh" "$LIB" "$@" < /dev/null > "$TMP/band.$1.$2.$3" 2>&1
    RC=$?
    OUT="$(< "$TMP/band.$1.$2.$3")"
}
for spec in "scan 65600 lines|__COUNTS__:1:1:0" "filter 65600 lines|[WARN] the last line" "print 65600 lines|same [WARN] the last line" \
            "filter 80000 lines|[WARN] the last line" "print 80000 lines|same [WARN] the last line" \
            "filter 20000 single|[WARN] the last line" "print 20000 single|same [WARN] the last line"; do
    args="${spec%%|*}" want="${spec#*|}"
    kt_test_start "64K: $args — the child under timeout ends and gives '$want'"
    if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"; continue; fi
    a3=${args##* } a1=${args%% *} a2=${args#* }
    kt062_band "$a1" "${a2%% *}" "$a3"
    if [[ "$RC" == 0 && "$OUT" == "$want" ]]; then
        kt_test_pass "$args: rc 0, $OUT"
    else
        kt_test_fail "$args: rc=$RC (124/137 = hung) out=$(printf '%q' "${OUT:0:200}")"
    fi
done

kt_test_start "64K: ktests.sh on a test file printing 65500 bytes ends and passes (timeout 40 s)"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
    mkdir -p "$TMP/big" "$TMP/big.tmp"
    printf '%s\n' 'kt_test_init "RaBig" "$(dirname "$0")"' 'kt_test_start "a"; kt_test_pass "a"' \
        "printf -v s '%*s' 65500 ''; printf '%s\n' \"\${s// /x}\"" > "$TMP/big/001_Big.sh"
    TMPDIR="$TMP/big.tmp" "$KT_TIMEOUT" -k 3 40 env -u KTESTS_LIB_DIR "$BASH" "$LIB/ktests.sh" "$TMP/big" "RaBig" -m single \
        < /dev/null > "$TMP/big.out" 2>&1   # a file, not a pipe (see kt062_band)
    rc=$?
    out="$(< "$TMP/big.out")"
    if [[ "$rc" == 0 && "$out" == *"Total tests: 1"* ]]; then
        kt_test_pass "rc 0"
    else
        kt_test_fail "rc=$rc (124/137 = hung) | $(printf '%s' "$out" | tail -n 5 | cut -c1-200 | tr '\n' '|')"
    fi
fi

kt_test_start "info (not gated): the scan of a 60 KB capture, the old read loop vs kt_runner_scan_capture"
s=""; line="[PASS] 0123456789012345678901234567890123456789012345678901234567890123456789"
while (( ${#s} < 60000 )); do s+="$line"$'\n'; done
s+="__COUNTS__:1:1:0"
t0=${EPOCHREALTIME/[.,]/}
n=0
while IFS= read -r x || [[ -n "$x" ]]; do n=$(( n + 1 )); done <<< "$s"
t1=${EPOCHREALTIME/[.,]/}
kt_runner_scan_capture "$s" ""
t2=${EPOCHREALTIME/[.,]/}
kt_test_pass "old read loop $(( (t1 - t0) / 1000 )) ms ($n lines), scan_capture $(( (t2 - t1) / 1000 )) ms"

# ---- T3: timing_check -------------------------------------------------------
kt_test_start "T3: timing_check calls a run FUNC-FAIL when a functional [FAIL] follows a Latin-1 line (and a timing [FAIL] matches --timing)"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
    mkdir -p "$TMP/tc/tests" "$TMP/tc.tmp"
    printf '%s\n' '#!/usr/bin/env bash' 'D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' \
        "exec \"$LIB/ktests.sh\" \"\$D\" \"TcFx\" '.*' \"\$@\"" > "$TMP/tc/tests/tests.sh"
    printf '%s\n' 'kt_test_init "TcFx" "$(dirname "$0")"' \
        'kt_test_start "timing"; kt_test_fail "timing: took 9 ms (limit 1)"' \
        'kt_test_start "func"' \
        "echo \"data: caf$L\"" \
        'kt_test_fail "func: wrong value"' > "$TMP/tc/tests/001_Tc.sh"
    out="$(cd "$TMP" && TMPDIR="$TMP/tc.tmp" "$KT_TIMEOUT" -k 10 120 env -u KTESTS_LIB_DIR "$BASH" "$LIB/tools/timing_check.sh" \
        --storm 0 --reps 1 --timeout 60 --timing 'took [0-9]+ ms' "$TMP/tc/tests" < /dev/null 2>&1)"
    rc=$?
    row="$(printf '%s\n' "$out" | grep -a 'storm=0 ')"
    if [[ "$rc" == 1 && "$row" == *" FUNC-FAIL "* && "$row" == *"func: wrong value"* ]]; then
        kt_test_pass "${row//$'\n'/ | }"
    else
        kt_test_fail "rc=$rc row=$(printf '%q' "$row") | $(printf '%s' "$out" | tail -n 4 | tr '\n' '|')"
    fi
fi

# ---- T4, T5: gate.sh --------------------------------------------------------
kt_test_start "T4: gate --changed indexes a kcl unit whose neighbour's kk.uses line ends in a Latin-1 comment"
mkdir -p "$TMP/g4/kcl/aa" "$TMP/g4/kcl/bb"
printf '%s\n' 'kk.unit AA' "kk.uses tpipe   # v${L}rifi${L}" > "$TMP/g4/kcl/aa/aa.sh"
printf '%s\n' 'kk.unit BB' 'kk.uses AA' > "$TMP/g4/kcl/bb/bb.sh"
got="$("$BASH" -c '
    source "$1/tools/gate.sh"
    _KT_GATE_ROOT="$2" _KT_GATE_CHG_TMP="$2/chg.tmp"
    _kt_gate_chg_index
    printf "%s\n" "${!_KT_GATE_U_FILE[@]}" | LC_ALL=C sort | tr "\n" " "
    printf "| bb=[%s]" "${_KT_GATE_F_USES[kcl/bb/bb.sh]-}"
' _ "$LIB" "$TMP/g4" < /dev/null 2>&1)"
if [[ "$got" == "AA BB | bb=[ AA ]" ]]; then kt_test_pass "$got"; else kt_test_fail "got $(printf '%q' "$got") (want 'AA BB | bb=[ AA ]')"; fi

kt_test_start "T4: gate --changed keeps the uses of a kk.uses line that ends in a Latin-1 comment"
got="$("$BASH" -c '
    source "$1/tools/gate.sh"
    _KT_GATE_ROOT="$2" _KT_GATE_CHG_TMP="$2/chg.tmp"
    _kt_gate_chg_index
    printf "aa=[%s]" "${_KT_GATE_F_USES[kcl/aa/aa.sh]-}"
' _ "$LIB" "$TMP/g4" < /dev/null 2>&1)"
# under C.UTF-8 the old `kk\.uses[[:space:]]+(.*)$` did not match the line at all
if [[ "$got" == "aa=[ tpipe ]" ]]; then kt_test_pass "$got"; else kt_test_fail "got $(printf '%q' "$got") (want 'aa=[ tpipe ]')"; fi

kt_test_start "T5: gate hang dump, a row whose command line ends in a Latin-1 byte keeps no LF"
got="$("$BASH" -c '
    source "$1/tools/gate.sh"
    L=$'"'"'\xe9'"'"'
    n="" el="" c=""
    _kt_gate_hang_row "1|12s|bash 001_x.sh caf$L"
    printf "%s|%s|%q" "$n" "$el" "$c"
' _ "$LIB" < /dev/null 2>&1)"
want="1|12s|$(printf '%q' "bash 001_x.sh caf$L")"
if [[ "$got" == "$want" ]]; then kt_test_pass "$got"; else kt_test_fail "got $(printf '%q' "$got") (want $(printf '%q' "$want"))"; fi

# ---- T6: kt_proc_cwd (FreeBSD procstat) -------------------------------------
kt_test_start "T6: the procstat cwd row is found after a row whose NAME ends in a Latin-1 byte, and a Latin-1 cwd keeps no LF"
P1=" 4242 bash  text v r r-------  -       - -   /tmp/caf$L"$'\n'" 4242 bash   cwd v d r-------  -       - -   /home/u/repo"$'\n'" 4242 bash  root v d r-------  -       - -   /"
P2=" 4242 bash  text v r r-------  -       - -   /usr/local/bin/bash"$'\n'" 4242 bash   cwd v d r-------  -       - -   /tmp/caf$L"$'\n'" 4242 bash  root v d r-------  -       - -   /"
_kt_proc_procstat_cwd "$P1"; r1="$REPLY"
_kt_proc_procstat_cwd "$P2"; r2="$REPLY"
if [[ "$r1" == /home/u/repo && "$r2" == "/tmp/caf$L" ]]; then
    kt_test_pass "both cwd rows found"
else
    kt_test_fail "after a Latin-1 row: $(printf '%q' "$r1") (want /home/u/repo); a Latin-1 cwd: $(printf '%q' "$r2") (want $(printf '%q' "/tmp/caf$L"))"
fi

# kt062_sleeper CWD ARG... — a background bash (not exec'd into sleep: `; :`)
# whose argv ends in ARG...; it ends with this file's shell. PID = its pid.
kt062_sleeper() {
    local d="$1"; shift
    ( cd "$d" && exec "$BASH" -c 'while kill -0 "$1" 2>/dev/null; do sleep 1; done; :' kt062sleeper "$$" "$@" ) < /dev/null > /dev/null 2>&1 &
    PID=$!
}
kt062_unsleep() { kill -KILL "$@" 2>/dev/null; wait "$@" 2>/dev/null; return 0; }
# kt062_poll CMD... — runs CMD every 0.1 s until it succeeds, 5 s at most
kt062_poll() {
    local i
    for (( i = 0; i < 50; i++ )); do "$@" && return 0; sleep 0.1; done
    return 1
}

kt_test_start "T6 FreeBSD: kt_proc_cwd of a process in a directory caf<E9> (SKIP elsewhere)"
if [[ "$(uname -s 2>/dev/null)" != FreeBSD ]] || ! command -v procstat >/dev/null 2>&1; then
    kt_test_pass "SKIP: FreeBSD with procstat only"
else
    # procstat prints its NAME column through libxo, which takes it as UTF-8:
    # a NAME that is not valid UTF-8 (caf<E9>) is dropped whole, in every
    # locale (`--libxo=text,warn`: "invalid UTF-8 character: e9/3"), and the
    # cwd row ends after the PRO column (FreeBSD 15.1). So the Latin-1 cwd
    # reads "" exactly when procstat's own cwd row has no NAME (awk: NF 9),
    # never the root row after it. The same path spelled in UTF-8 (caf<C3 A9>)
    # must come back byte for byte, with no LF: libxo writes NAME in the
    # locale's charset, and kt_proc_cwd under LC_ALL=C got caf<E9> for it.
    U=$'\xc3\xa9'
    mkdir -p "$TMP/caf$L" "$TMP/caf$U"
    pd="$(cd -P "$TMP/caf$L" && pwd -P)"
    pu="$(cd -P "$TMP/caf$U" && pwd -P)"
    kt062_sleeper "$TMP/caf$L"; s1=$PID
    kt062_sleeper "$TMP/caf$U"; s2=$PID
    # nf = the field count of procstat's cwd row for s1 ("" without one)
    kt062_t6_cwd() {
        nf="$(LC_ALL=C.UTF-8 exec procstat -h -f "$s1" 2>/dev/null | LC_ALL=C awk '$3 == "cwd" { print NF }')"
        kt_proc_cwd "$s1"; r="$REPLY"
        kt_proc_cwd "$s2"; ru="$REPLY"
        [[ ( "$nf" == 9 || "$r" == "${pd%"caf$L"}caf"* ) && "$ru" == "$pu" ]]
    }
    kt062_poll kt062_t6_cwd
    kt062_unsleep "$s1" "$s2"
    if [[ "$ru" != "$pu" ]]; then
        kt_test_fail "UTF-8 cwd $(printf '%q' "$ru") (want $(printf '%q' "$pu"))"
    elif [[ "$nf" == 9 && -z "$r" ]]; then
        kt_test_pass "UTF-8 cwd $(printf '%q' "$ru"); Latin-1 cwd \"\" (procstat drops a non-UTF-8 NAME: its cwd row has $nf fields)"
    elif [[ "$nf" != 9 && "$r" == "${pd%"caf$L"}caf"* && "$r" != *$'\n'* ]]; then
        # a procstat that prints the byte (raw or escaped): found, with no LF
        kt_test_pass "UTF-8 cwd $(printf '%q' "$ru"); Latin-1 cwd $(printf '%q' "$r")"
    else
        kt_test_fail "Latin-1 cwd $(printf '%q' "$r") with procstat's cwd row of ${nf:-no} fields (want \"\" for 9 fields, else $(printf '%q' "$pd") or its escaped spelling)"
    fi
fi

# ---- T7: the ps backend's table (macOS, FreeBSD) — a probe --------------------
kt_test_start "T7 probe (macOS/FreeBSD, SKIP elsewhere): a process whose argv holds caf<E9> and a lead byte before a space stays one row in kt_proc_snapshot, the next one too"
os="$(uname -s 2>/dev/null)"
if [[ "$os" != Darwin && "$os" != FreeBSD ]]; then
    kt_test_pass "SKIP: macOS / FreeBSD only ($os)"
else
    kt_proc_init
    if [[ "$KT_PROC_BACKEND" != ps ]]; then
        kt_test_pass "SKIP: backend $KT_PROC_BACKEND, not ps"
    else
        kt062_sleeper "$TMP" "$L x" "kt062a$$" "caf$L"; s1=$PID
        kt062_sleeper "$TMP" "kt062b$$"; s2=$PID
        kt062_t7_ps() {
            raw="$(TZ=UTC0 LC_ALL=C exec ps "${_KTP_PSARGS[@]}" 2>/dev/null)"
            [[ "$raw" == *"kt062a$$"* && "$raw" == *"kt062b$$"* ]]
        }
        kt062_poll kt062_t7_ps
        hi=no; [[ "$(printf '%s\n' "$raw" | LC_ALL=C grep -a "kt062a$$" | LC_ALL=C tr -d '\000-\177' | wc -c)" -gt 0 ]] && hi=yes
        kt_proc_snapshot --cmd KT062_
        c1="${KT062_CMD[$s1]-<none>}" c2="${KT062_CMD[$s2]-<none>}"
        p1="${KT062_PP[$s1]-<none>}" p2="${KT062_PP[$s2]-<none>}"
        kt062_unsleep "$s1" "$s2"
        if [[ "$p1" == "$$" && "$p2" == "$$" && "$c1" == *"kt062a$$"* && "$c1" != *$'\n'* \
              && "$c1" != *"kt062b$$"* && "$c2" == *"kt062b$$"* ]]; then
            kt_test_pass "one row each (ps printed a raw byte >= 0x80: $hi); cmd $(printf '%q' "$c1")"
        else
            kt_test_fail "fix T7 (PLAN DK3): ppid $p1/$p2 (want $$), cmd1 $(printf '%q' "$c1"), cmd2 $(printf '%q' "$c2"); raw byte >= 0x80 from ps: $hi"
        fi
    fi
fi

# ---- T8: the pin under a readonly LC_ALL -----------------------------------
# kt062_pin SETUP — a child bash runs SETUP, sources ktest.sh, then prints
# "reached"; ERR = its stderr, GOT = its stdout
kt062_pin() {
    GOT="$("$BASH" -c "$1"'; source "$1/ktest.sh"; echo "reached LC_ALL=${LC_ALL-<unset>} LANG=${LANG-<unset>}"' _ "$LIB" 2> "$TMP/pin.err" < /dev/null)"
    ERR="$(< "$TMP/pin.err")"
}
for spec in "readonly LC_ALL=C.UTF-8|reached LC_ALL=C.UTF-8 LANG=C.UTF-8" \
            "readonly LC_ALL=C; set -e|reached LC_ALL=C LANG=C.UTF-8" \
            "unset LC_ALL; declare -r LC_ALL; set -u|reached LC_ALL=<unset> LANG=C.UTF-8" \
            "readonly LANG=C.UTF-8; set -eu|reached LC_ALL=C.UTF-8 LANG=C.UTF-8" \
            "unset LC_ALL LANG; set -u|reached LC_ALL=C.UTF-8 LANG=C.UTF-8"; do
    setup="${spec%%|*}" want="${spec#*|}"
    kt_test_start "T8: ktest.sh sourced after '$setup': nothing on stderr, the next line runs ($want)"
    kt062_pin "$setup"
    if [[ "$GOT" == "$want" && -z "$ERR" ]]; then
        kt_test_pass "$GOT"
    else
        kt_test_fail "stdout=$(printf '%q' "$GOT") stderr=$(printf '%q' "$ERR")"
    fi
done

kt_test_log "062_ReadLocale.sh completed"
