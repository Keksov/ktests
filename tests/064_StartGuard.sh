#!/usr/bin/env bash
# StartGuard — a test file whose shell hangs before its first command (a fault of
# the Git-bash runtime; docs/dev/START_GUARD.md) is ended and started once more;
# the second time it is a FAILED file; a file that has begun is never touched.
#
# The hang is made with a false shell: the nested ktests.sh is sourced in a bash
# whose BASH names a script that spins, deaf to TERM, for the chosen starts of
# the chosen files and execs the real bash for all others.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KTESTS_LIB_DIR="$SCRIPT_DIR/.."
source "$KTESTS_LIB_DIR/ktest.sh"

kt_test_init "StartGuard" "$SCRIPT_DIR" "$@"

TMP="$(kt_fixture_tmpdir)"
LIB="$(cd "$KTESTS_LIB_DIR" && pwd)"
# long enough for a real bash to start on a loaded runner
LIMIT=10

# fakebash -c SCRIPT FILE: start N of FILE spins when N <= the number in
# STATE/hang.NAME, else the real bash
cat > "$TMP/fakebash" <<EOF
#!$BASH
name=\${3##*/}
n=0
while [[ -e "\$KT064_STATE/start.\$name.\$(( n + 1 ))" ]]; do n=\$(( n + 1 )); done
n=\$(( n + 1 ))
echo "\$\$" > "\$KT064_STATE/start.\$name.\$n"
h=0
[[ -e "\$KT064_STATE/hang.\$name" ]] && read -r h < "\$KT064_STATE/hang.\$name"
if (( n <= h )); then
    trap '' TERM INT HUP
    while :; do :; done
fi
exec "$BASH" "\$@"
EOF
chmod +x "$TMP/fakebash"

# kt064_suite NAME — a suite of three files; each leaves a line in STATE/ran.FILE
# when its body runs
kt064_suite() {
    local d="$TMP/$1" n
    mkdir -p "$d/tests" "$d/state" "$d/tmp"
    for n in 001_A 002_B 003_C; do
        printf '%s\n' "kt_test_init \"$n\" \"\$(dirname \"\$0\")\"" \
            "echo ran >> \"\$KT064_STATE/ran.$n.sh\"" \
            "echo \"\${#BASH_EXECUTION_STRING}\" > \"\$KT064_STATE/len\"" \
            "[[ -e \"\$KT064_STATE/slow.$n.sh\" ]] && sleep $(( LIMIT * 2 ))" \
            "kt_test_start one; kt_test_pass one" > "$d/tests/$n.sh"
    done
}
# kt064_run NAME ARGS... — the nested run; NAME/{out,rc,summary}
kt064_run() {
    local d="$TMP/$1"
    shift
    KT064_STATE="$d/state" TMPDIR="$d/tmp" KT_SUMMARY_FILE="$d/summary" KT_START_LIMIT=$LIMIT \
        "$BASH" -c 'BASH="$1"; k="$2"; shift 2; source "$k" "$@"' _ "$TMP/fakebash" "$LIB/ktests.sh" \
        "$d/tests" "suite" "$@" > "$d/out" 2>&1 < /dev/null
    echo "$?" > "$d/rc"
}
# kt064_look NAME — R = "rc=… sum=[line 1] hung=[…] file=[…] starts=a/b/c ran=a/b/c"
kt064_look() {
    local d="$TMP/$1" n l s="" r="" h="" f="" c
    local -a L=() B=()
    mapfile -t L < "$d/summary"
    for l in "${L[@]:1}"; do
        case "$l" in "hung "*) h+="${l#hung };" ;; "file "*) f+="${l#file };" ;; *) f+="?$l;" ;; esac
    done
    for n in 001_A.sh 002_B.sh 003_C.sh; do
        c=0; while [[ -e "$d/state/start.$n.$(( c + 1 ))" ]]; do c=$(( c + 1 )); done
        s+="${s:+/}$c"
        c=0; [[ -e "$d/state/ran.$n" ]] && { mapfile -t B < "$d/state/ran.$n"; c=${#B[@]}; }
        r+="${r:+/}$c"
    done
    R="rc=$(< "$d/rc") sum=[${L[0]}] hung=[$h] file=[$f] starts=$s ran=$r"
}
# kt064_left NAME — REPLY = the recorded shells of the files that hung and live on
kt064_left() {
    local f p out=""
    for f in "$TMP/$1"/state/start.002_B.sh.*; do
        read -r p < "$f"
        kt_proc_cmd "$p"
        [[ "$REPLY" == *fakebash* ]] && out+="$p "
    done
    REPLY="$out"
}

for s in once twice single long; do kt064_suite "$s"; done
echo 1 > "$TMP/once/state/hang.002_B.sh"
echo 2 > "$TMP/twice/state/hang.002_B.sh"
echo 1 > "$TMP/single/state/hang.002_B.sh"
: > "$TMP/long/state/slow.002_B.sh"
# side by side: each waits for the limit
pids=()
kt064_run once --mode threaded & pids+=($!)
kt064_run twice --mode threaded & pids+=($!)
kt064_run single --mode single & pids+=($!)
kt064_run long --mode threaded & pids+=($!)
wait "${pids[@]}"

for s in once single; do
    kt_test_start "$s: a start that hangs is ended and made again: the file passes, its body ran once, [WARN] in the log, 'hung 1' in the summary"
    kt064_look "$s"; kt064_left "$s"
    if [[ "$R" == "rc=0 sum=[3 3 0 0] hung=[1 002_B.sh;] file=[] starts=1/2/1 ran=1/1/1" && -z "$REPLY" \
          && "$(< "$TMP/$s/out")" == *"[WARN] 002_B.sh: its shell hung before its first command; stopped after $LIMIT s and started again"* ]]; then
        kt_test_pass "$R"
    else
        kt_test_fail "$R left=[$REPLY] out: $(tail -n 5 "$TMP/$s/out")"
    fi
done

kt_test_start "twice: a second hang is a FAILED file with its reason; no third start, its body never ran, the other files are not lost"
kt064_look twice; kt064_left twice
if [[ "$R" == "rc=1 sum=[3 2 1 1] hung=[2 002_B.sh;] file=[002_B.sh;] starts=1/2/1 ran=1/0/1" && -z "$REPLY" \
      && "$(< "$TMP/twice/out")" == *"[FAIL] 002_B.sh: not run: its shell hung before its first command, twice, and was stopped after $LIMIT s each time"* ]]; then
    kt_test_pass "$R"
else
    kt_test_fail "$R left=[$REPLY] out: $(tail -n 5 "$TMP/twice/out")"
fi

kt_test_start "long: a file that has begun and takes twice the limit is not touched"
kt064_look long
if [[ "$R" == "rc=0 sum=[3 3 0 0] hung=[] file=[] starts=1/1/1 ran=1/1/1" && "$(< "$TMP/long/out")" != *"[WARN]"* ]]; then
    kt_test_pass "$R"
else
    kt_test_fail "$R out: $(tail -n 5 "$TMP/long/out")"
fi

kt_test_start "the script of a file's shell is short (<= 1250 characters): the file's name comes after it, and FreeBSD's ps cuts the row at 2048 (061 needs the name)"
R="$(< "$TMP/long/state/len")"
if [[ "$R" =~ ^[0-9]+$ ]] && (( R > 100 && R <= 1250 )); then kt_test_pass "$R"; else kt_test_fail "[$R]"; fi

# ---- the mark: who creates it first ------------------------------------------
# No guard process here: the marks of the next starts are there already, as if
# the guard had given these shells up and they woke up after it.
# kt064_one N — run one file in this shell with the marks of its first N starts taken
kt064_one() {
    local i; local -a B=()
    _KT_SG_DIR="$TMP/marks.$1" _KT_SG_SLOT=0 _KT_SG_SEQ=0
    mkdir -p "$_KT_SG_DIR"
    : > "$TMP/body.$1"
    printf '%s\n' "echo ran >> \"$TMP/body.$1\"" 'kt_test_start one; kt_test_pass one' > "$TMP/005_One.sh"
    for (( i = 1; i <= $1; i++ )); do : > "$_KT_SG_DIR/run.0.$i"; : > "$_KT_SG_DIR/run.0.$i.stopped"; done
    kt_runner_execute_single_test "$TMP/005_One.sh"
    _KT_SG_DIR=""
    mapfile -t B < "$TMP/body.$1"
    R="counts=$count_total:$count_passed:$count_failed hung=$count_hung ran=${#B[@]}"
}
for c in "0|counts=1:1:0 hung=0 ran=1" "1|counts=1:1:0 hung=1 ran=1" "2|counts=1:0:1 hung=2 ran=0"; do
    kt_test_start "a shell that comes ${c%%|*} time(s) after the guard gave it up leaves without running the file"
    kt064_one "${c%%|*}"
    if [[ "$R" == "${c#*|}" ]]; then kt_test_pass "$R"; else kt_test_fail "$R (want ${c#*|})"; fi
done

kt_test_start "a shell that cannot create its mark does not run the file (the guard could stop it in the middle): FAILED with that reason"
_KT_SG_DIR="$TMP/marks.x" _KT_SG_SLOT=0 _KT_SG_SEQ=0
mkdir -p "$_KT_SG_DIR"; : > "$TMP/body.0"
# a link that leads nowhere: it cannot be created again, and -e says no
if ! ln -s "$TMP/no/where" "$_KT_SG_DIR/run.0.1" 2>/dev/null || [[ ! -L "$_KT_SG_DIR/run.0.1" ]]; then
    kt_test_pass "SKIP: no dangling link can be made here"
else
    printf '%s\n' "echo ran >> \"$TMP/body.0\"" 'kt_test_start one; kt_test_pass one' > "$TMP/005_One.sh"
    kt_runner_execute_single_test "$TMP/005_One.sh"
    if [[ "$count_failed" == 1 && ! -s "$TMP/body.0" && "$output_content" == *"not run: cannot create its start mark"* ]]; then
        kt_test_pass "counts $count_total:$count_passed:$count_failed, not run"
    else
        kt_test_fail "counts $count_total:$count_passed:$count_failed body=[$(< "$TMP/body.0")] out: $output_content"
    fi
fi
_KT_SG_DIR=""

# ---- whom the guard ends -----------------------------------------------------
kt_test_start "the guard ends the child of its worker only: a process with another parent, or of a slot that has changed, lives on"
sleep 60 & p=$!
disown "$p"   # no `Killed` in the log
mkdir -p "$TMP/slots"
me=$BASHPID
__kt_fd=""
echo "$p 1 m" > "$TMP/slots/slot.0"
_kt_sg_kill "$TMP/slots/slot.0" "$p 1 m"
kill -0 "$p" 2>/dev/null && a=lives || a=gone
_kt_sg_kill "$TMP/slots/slot.0" "$p $BASHPID m"
kill -0 "$p" 2>/dev/null && b=lives || b=gone
echo "$p $BASHPID m" > "$TMP/slots/slot.0"
_kt_sg_kill "$TMP/slots/slot.0" "$p $BASHPID m"
for (( i = 0; i < 50; i++ )); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
kill -0 "$p" 2>/dev/null && c=lives || c=gone
if [[ "$a $b $c" == "lives lives gone" ]]; then kt_test_pass "other parent: $a, other slot: $b, its own: $c"; else kt_test_fail "other parent: $a, other slot: $b, its own: $c"; fi

kt_test_start "looks that fail twice do not end the rescue, and a process deaf to KILL gets the Windows-side kill"
sleep 60 & p=$!
disown "$p"
echo "$p $BASHPID m" > "$TMP/slots/slot.0"
R="$(
    looks=0
    eval "real_$(declare -f kt_proc_ppid)"
    kt_proc_ppid() { looks=$(( looks + 1 )); if (( looks <= 2 )); then REPLY=""; else real_kt_proc_ppid "$1"; fi; }
    kill() { :; }
    kt_proc_winkill() { echo "winkill at look $looks"; builtin kill -KILL "$1"; }
    _kt_sg_nap() { sleep 0.02; }
    _kt_sg_kill "$TMP/slots/slot.0" "$p $me m"
)"
kill -0 "$p" 2>/dev/null && a=lives || a=gone
if [[ "$R" == "winkill at look 20" && "$a" == gone ]]; then kt_test_pass "$R"; else kt_test_fail "[$R] the process $a"; fi

kt_test_start "a process that nothing ends is given up after 50 rounds, with a [WARN]"
sleep 60 & p=$!
disown "$p"
echo "$p $BASHPID m" > "$TMP/slots/slot.0"
R="$(
    n=0
    kill() { n=$(( n + 1 )); }
    kt_proc_winkill() { n=$(( n + 100 )); }
    _kt_sg_nap() { sleep 0.01; }
    _kt_sg_kill "$TMP/slots/slot.0" "$p $me m"
    echo "n=$n"
)"
kill -KILL "$p" 2>/dev/null
if [[ "$R" == "[WARN] start guard: process $p hung before its first command and cannot be ended"$'\n'"n=250" ]]; then
    kt_test_pass "${R//$'\n'/ | }"
else
    kt_test_fail "$R"
fi

# ---- the workers -------------------------------------------------------------
kt_test_start "a test file of the threaded mode is not deaf to INT and QUIT (its worker is a background job)"
mkdir -p "$TMP/sig"
for n in 1 2; do
    printf '%s\n' 'g=; trap "g+=I" INT; trap "g+=Q" QUIT; kill -INT $$; kill -QUIT $$' \
        'kt_test_start "got"; if [[ "$g" == IQ ]]; then kt_test_pass "got"; else kt_test_fail "got [$g]"; fi' > "$TMP/sig/00$n.sh"
done
st=$TESTS_TOTAL sp=$TESTS_PASSED sf=$TESTS_FAILED
TESTS_TOTAL=0 TESTS_PASSED=0 TESTS_FAILED=0
TMPDIR="$TMP" kt_runner_execute_threaded "$TMP/sig/001.sh" "$TMP/sig/002.sh" > "$TMP/sig.out" 2>&1
R="$TESTS_TOTAL:$TESTS_PASSED:$TESTS_FAILED"
TESTS_TOTAL=$st TESTS_PASSED=$sp TESTS_FAILED=$sf FAILED_TEST_FILES=()
if [[ "$R" == "2:2:0" ]]; then kt_test_pass "$R"; else kt_test_fail "$R: $(tail -n 4 "$TMP/sig.out")"; fi

# ---- the gate ----------------------------------------------------------------
# the fixture's tests.sh makes the first N starts of 002 hang (N in its file `hang`)
if kt_need_timeout; then   # setup: needs timeout (its cases SKIP without it)
    bash "$LIB/tests/gate_fixtures/mkroot.sh" "$TMP/root" hungstart=once hungstart=twice
    echo 1 > "$TMP/root/once/tests/hang"
    echo 2 > "$TMP/root/twice/tests/hang"
    "$KT_TIMEOUT" -k 10 150 bash "$LIB/tools/gate.sh" --root "$TMP/root" --out "$TMP/gate" --timeout 100 --rerun-failed 1 once twice \
        > "$TMP/gate.out" 2>&1 < /dev/null
    RC=$?
    l1="" l2=""
    while IFS= read -r l; do
        case "$l" in "[1/"*) l1="$l" ;; "[2/"*) l2="$l" ;; esac
    done < "$TMP/gate.out"
fi
kt_test_start "gate: a file started again: PASS, and the cell's line and its reason say so"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
elif [[ "$l1" == *" PASS "*"(hung start: 002_late.sh (started again))"* \
        && "$(< "$TMP/gate/cells/001/result")" == *"reason=hung start: 002_late.sh (started again)"* ]]; then
    kt_test_pass "$l1"
else
    kt_test_fail "rc=$RC [$l1] $(tail -n 8 "$TMP/gate.out")"
fi
kt_test_start "gate: a file that never started: the cell failed, its rerun passed, FLAKY names the hang (rc 4)"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
elif [[ "$RC" == 4 && "$l2" == *" FLAKY "*"rerun 1 passed: 002_late.sh; hung start: 002_late.sh (twice, never ran))"* ]]; then
    kt_test_pass "$l2"
else
    kt_test_fail "rc=$RC [$l2] $(tail -n 8 "$TMP/gate.out")"
fi
