#!/usr/bin/env bash
# GateHangDump. A cell that times out gets cells/NNN/hang.txt, written BEFORE
# its group is stopped (the threaded runner holds a file's output in memory
# and removes its results dir on TERM, so log.txt is empty then — the macOS
# kcl/fv.dlg TIMEOUTs of 2026-12 showed nothing else): the test files
# finished (from the runner's result files, with counts) and running (named
# by the cell's process tree), the tree itself (pid ppid pgid elapsed state
# wchan command), and the tail of the running file's partial log (its HOME).
# The progress line gets a `hang:` excerpt. Fixture gate_fixtures/hangdump:
# 001_quick.sh passes, 002_sleeper.sh writes $HOME/sleeper.log and sleeps 25 s
# (a forked sleep) past --timeout 15; in threaded and in single mode.
#
# On a fake root (gate_fixtures/mkroot.sh) in this file's private tmp; the
# gate bounded by `timeout`; the end checks nothing carrying the tmp path is
# left.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KTESTS_LIB_DIR="$SCRIPT_DIR/.."
source "$KTESTS_LIB_DIR/ktest.sh"

kt_test_init "GateHangDump" "$SCRIPT_DIR" "$@"

TMP="$(kt_fixture_tmpdir)"
LIB="$(cd "$KTESTS_LIB_DIR" && pwd)"
G="$LIB/tools/gate.sh"
MK="$LIB/tests/gate_fixtures/mkroot.sh"
unset KT_GATE_BASHES

# kt061_has FILE TEXT — rc 0 when a line of FILE contains TEXT
kt061_has() {
    local l
    while IFS= read -r l; do [[ "$l" == *"$2"* ]] && return 0; done < "$1"
    return 1
}
# kt061_row FILE — rc 0 when hang.txt FILE has a process row whose command is `sleep 25`
kt061_row() {
    local l
    while IFS= read -r l; do [[ "$l" =~ ^\ *[0-9]+\ +[0-9]+\ +[0-9]+\ +[0-9?]+s?\ .*\ sleep\ 25$ ]] && return 0; done < "$1"
    return 1
}

if kt_need_timeout; then   # setup: needs timeout (its cases SKIP without it)
R="$TMP/root"; O="$TMP/out"
bash "$MK" "$R" hangdump
# cells: 1 threaded, 2 single (15 s: under a loaded suite a 2-file cell took 7 s on cygwin)
"$KT_TIMEOUT" -k 10 150 bash "$G" --root "$R" --out "$O" --timeout 15 --mode both all > "$TMP/g.out" 2>&1 < /dev/null
RC=$?
og="$(cat "$TMP/g.out")"
fi   # kt_need_timeout (setup)

kt_test_start "threaded: TIMEOUT, hang.txt names 002_sleeper.sh running and 001_quick.sh finished (2/2)"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
H="$O/cells/001/hang.txt"
if [[ "$RC" == 1 && -f "$H" ]] && kt061_has "$H" "running:  002_sleeper.sh (pid " && kt061_has "$H" "finished: 001_quick.sh 2/2" \
   && kt061_has "$H" "== test files: 2 in "; then
    kt_test_pass "rc=$RC"
else
    kt_test_fail "rc=$RC hang.txt: $( [[ -f "$H" ]] && head -c 3000 "$H" || echo missing) | ${og//$'\n'/ | }"
fi
fi   # kt_need_timeout

kt_test_start "threaded: the process tree in hang.txt lists the sleep, the partial log's tail is there"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
H="$O/cells/001/hang.txt"
if [[ -f "$H" ]] && kt061_row "$H" && kt061_has "$H" "    PID    PPID    PGID  ELAPSED STATE WCHAN" \
   && kt061_has "$H" "gfx-hangdump: about to sleep" && kt061_has "$H" "sleeper.log: 2 line(s)"; then
    kt_test_pass "tree + partial log"
else
    kt_test_fail "hang.txt: $( [[ -f "$H" ]] && head -c 4000 "$H" || echo missing)"
fi
fi   # kt_need_timeout

kt_test_start "the progress line's excerpt: the running file and its sleep, the path of hang.txt"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
l1="" s1=0
while IFS= read -r l; do
    [[ "$l" == "        hang: running 002_sleeper.sh (pid "*"; 1/2 finished (cells/001/hang.txt)" ]] && l1="$l"
    [[ -n "$l1" && "$l" == "        hang: "*" sleep 25" ]] && s1=1
done <<< "$og"
if [[ -n "$l1" && "$s1" == 1 && "$og" == *" hangdump "*"TIMEOUT"*"(timeout 15s, group stopped)"* ]]; then
    kt_test_pass "[$l1]"
else
    kt_test_fail "${og//$'\n'/ | }"
fi
fi   # kt_need_timeout

kt_test_start "single mode: hang.txt names the running file and says there is no results dir"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
H="$O/cells/002/hang.txt"
if [[ -f "$H" ]] && kt061_has "$H" "running:  002_sleeper.sh (pid " && kt061_has "$H" "(no results dir " && kt061_row "$H"; then
    kt_test_pass "single"
else
    kt_test_fail "hang.txt: $( [[ -f "$H" ]] && head -c 3000 "$H" || echo missing)"
fi
fi   # kt_need_timeout

kt_test_start "nothing of this file's gates is left (by its tmp path)"
kt_proc_pids_gone "$TMP"
if [[ -z "$REPLY" ]]; then kt_test_pass "none"; else kt_test_fail "left: $REPLY"; fi

kt_test_log "061_GateHangDump.sh completed"
