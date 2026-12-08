#!/usr/bin/env bash
# GroupStopWatchdog (ktests round 5, P3 review round 2: N1, N4; 2026-10-16).
#
# Since review R1 the run and the threaded workers are BACKGROUND process
# groups. Two holes found by the critic:
#   N1  a background group is stopped by SIGTTOU when it writes to a terminal
#       with `stty tostop` (and by SIGTSTP/SIGSTOP); kt_runner_group_stop then
#       sent TERM (pending on a stopped process) and `wait`ed forever. Now it
#       also sends CONT, and a group ignores TTOU/TTIN (its first command,
#       kt_runner_group_watchdog, sets `trap '' TTOU TTIN`).
#   N4  the watchdog opened the FIFO BY PATH in its background child: an open
#       that came after the runner had closed its writer blocked forever (an
#       orphan nothing can wake — not even SIGKILL on MSYS). Now the read end
#       is opened in the group's shell BEFORE the watchdog is spawned (no block:
#       the runner's read-write fd is a writer) and the watchdog reads that fd.
# Every child here runs under `timeout` and in its own process group, so a red
# run cannot hang the suite or signal it.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KTESTS_LIB_DIR="$SCRIPT_DIR/.."
source "$KTESTS_LIB_DIR/ktest.sh"

kt_test_init "GroupStopWatchdog" "$SCRIPT_DIR" "$@"

TMP="$(kt_fixture_tmpdir)"
LIB="$(cd "$KTESTS_LIB_DIR" && pwd)"
# `timeout --foreground` where timeout has it (GNU, FreeBSD); busybox's has not
# (Alpine; launch L2.1) — there the child is not put in a group of its own
# either: the bound is all that is needed here
KT044_TFG=(); kt_need_timeout && "$KT_TIMEOUT" --foreground 5 true </dev/null >/dev/null 2>&1 && KT044_TFG=( --foreground )

# ---- N1: a STOPPED group is still stopped and reaped by kt_runner_group_stop -
kt_test_start "kt_runner_group_stop ends a stopped group at once (TERM + CONT), the group is gone [N1]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
rm -f "$TMP/n1.pgid"
rc=0
"$KT_TIMEOUT" "${KT044_TFG[@]}" 20 bash -c '
source "$1/ktest.sh"
set -m
( while :; do sleep 1; done ) < /dev/null &
p=$!
set +m
printf "%s" "$p" > "$2/n1.pgid"
sleep 1
kill -STOP -- "-$p"
sleep 0.3
t0=$SECONDS
kt_runner_group_stop "$p"
kill -0 "$p" 2>/dev/null && exit 3
exit 0
' _ "$LIB" "$TMP" >/dev/null 2>&1 || rc=$?
pg="$(cat "$TMP/n1.pgid" 2>/dev/null)"
alive=no
if [[ -n "$pg" ]]; then
    kill -0 -- "-$pg" 2>/dev/null && alive=yes
    # never leave a stopped group behind, whatever the verdict
    kill -CONT -- "-$pg" 2>/dev/null; kill -KILL -- "-$pg" 2>/dev/null
fi
if [[ "$rc" == 0 && "$alive" == no ]]; then
    kt_test_pass "returned, group gone"
else
    kt_test_fail "rc=$rc (124 = group_stop hung) group alive=$alive"
fi
fi   # kt_need_timeout

# The P3 master-sweep flake (042 R1 case, bash 5.2 under load): on the Git
# (cygwin) runtime a group signal sent while a member is still in its exec
# handover is lost for it (probe: 20 of 20 `sleep`s forked just before the TERM
# outlived it, in the right group, parent gone). kt_runner_group_stop KILLs
# what is left after its grace (here 0.5 s, 20 groups; its /proc snapshot before
# the TERM usually outlasts the exec handover already).
kt_test_start "kt_runner_group_stop also ends a member forked just before the stop (a lost TERM: KILLed after the grace) [R1, sweep flake]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
# A red run names its rc and where it was (the TERM of the bound prints the
# group and the step; CI once showed only "[FAIL] " for this row or the next).
out="$("$KT_TIMEOUT" "${KT044_TFG[@]}" 120 bash -c '
source "$1/ktest.sh"
g="" i=0 at=start; trap "echo \"TERMed at group \$i of 20 (\$at) after \${SECONDS}s\"; kill -KILL -- -\$g -\$! 2>/dev/null; exit 143" TERM INT HUP   # a killed run takes its set -m groups along ($!: forked, g not yet set)
surv=0 list=""
for (( i = 0; i < 20; i++ )); do
    kill -0 "$3" 2>/dev/null || break   # owner-tied: the test file is gone (a killed run)
    f="$2/rf.$i"; : > "$f"
    at=fork
    set -m
    ( sleep 8 & echo "$!" > "$f"; wait ) < /dev/null &
    g=$!
    set +m
    at="pid file"
    e=$(( SECONDS + 20 )); while [[ ! -s "$f" ]] && (( SECONDS < e )); do :; done
    s=$(<"$f")
    at="group stop"
    kt_runner_group_stop "$g" 5
    at="sleep gone?"
    for (( k = 0; k < 10; k++ )); do kill -0 "$s" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$s" 2>/dev/null; then surv=$(( surv + 1 )); list+="$s "; kill -KILL "$s" 2>/dev/null; fi
done
echo "survivors=$surv [$list] ${SECONDS}s"
' _ "$LIB" "$TMP" "$$" 2>&1)"; rc=$?
if [[ "$out" == "survivors=0 "* ]]; then
    kt_test_pass "20 groups stopped right after a fork: $out"
else
    kt_test_fail "rc=$rc (124: the 120 s bound) [${out//$'\n'/ | }]"
fi
fi   # kt_need_timeout

# The same flake, second half: under load the exec'ing member is also invisible
# to `kill -0 -- -PGID` for tens of ms, so kt_runner_group_stop reads the
# members from /proc too (kt_runner_group_members: no fork, zombies dropped).
kt_test_start "kt_runner_group_members lists exactly a live group's members from /proc, nothing for a gone group [R1, sweep flake]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
out="$("$KT_TIMEOUT" "${KT044_TFG[@]}" 60 bash -c '
source "$1/ktest.sh"
g="" at=start; trap "echo \"TERMed (\$at) after \${SECONDS}s\"; kill -KILL -- -\$g -\$! 2>/dev/null; exit 143" TERM INT HUP   # a killed run takes its set -m groups along ($!: forked, g not yet set)
set -m
( sleep 8 & echo "$!" > "$2/gm.s"; wait ) < /dev/null &
g=$!
set +m
at="pid file"; e=$(( SECONDS + 20 )); while [[ ! -s "$2/gm.s" ]] && (( SECONDS < e )); do :; done
s=$(<"$2/gm.s")
# a member in its exec handover can be missing from /proc for a moment: poll (<= 10 s)
at="members poll"; for (( k = 0; k < 100; k++ )); do
    kt_runner_group_members "$g"; live=" $REPLY "
    [[ "$live" == *" $s "* ]] && break
    sleep 0.1
done
kt_runner_group_members "$$"; mine=" $REPLY "
at="group stop"; kt_runner_group_stop "$g"
kt_runner_group_members "$g"; gone="$REPLY"
kill -KILL "$s" 2>/dev/null
n=0; for p in $live; do n=$(( n + 1 )); done
[[ "$live" == *" $g "* && "$live" == *" $s "* && $n == 2 && "$mine" != *" $g "* && -z "$gone" ]] && echo OK || echo "live=[$live] mine=[$mine] gone=[$gone] g=$g s=$s"
' _ "$LIB" "$TMP" 2>&1)"; rc=$?
if ! kt_proc_init; then
    kt_test_pass "no process table here ($KT_PROC_WHY): the stop falls back to kill -0 -- -PGID"
elif [[ "$out" == OK ]]; then
    kt_test_pass "leader + sleep listed, not in the caller's group, empty once stopped"
else
    kt_test_fail "rc=$rc (124: the 60 s bound) [${out//$'\n'/ | }]"
fi
fi   # kt_need_timeout

# TERM ONCE, then KILL after the grace (supervisor decision 2026-10-16, P3b
# review): a TERM re-sent every 0.1 s cut a test's cleanup short (a trapped
# TERM inside its EXIT trap exits bash at once) and never ended a member that
# ignores TERM.
kt_test_start "kt_runner_group_stop: a TERM-ignoring member is KILLed after the grace, a member's 0.8 s cleanup trap runs to its end [R1, P3b review]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
out="$("$KT_TIMEOUT" "${KT044_TFG[@]}" 60 bash -c '
source "$1/ktest.sh"
g=""; trap "kill -KILL -- -\$g -\$! 2>/dev/null; exit 143" TERM INT HUP   # a killed run takes its set -m groups along ($!: forked, g not yet set)
d="$2/gs"; mkdir -p "$d"; rm -f "$d"/*
set -m
(
    ( trap "" TERM; exec sleep 12 ) &
    echo "$!" > "$d/ign"
    (
        # 0.8 s of cleanup without forking (a forked sleep can take 0.3 s under load)
        trap "if [[ -c /dev/ptmx ]] && exec {w}<>/dev/ptmx; then read -t 0.8 -u \$w _; else sleep 0.8; fi; echo done > \"$d/clean\"" EXIT
        trap "exit 143" TERM
        sleep 12 &
        echo "$BASHPID" > "$d/good"
        wait
    ) &
    wait
) < /dev/null &
g=$!
set +m
for (( k = 0; k < 100; k++ )); do [[ -s "$d/ign" && -s "$d/good" ]] && break; sleep 0.1; done
sleep 0.5
i=$(<"$d/ign")
t0=${EPOCHREALTIME/[.,]/}
kt_runner_group_stop "$g" 30
dt=$(( (${EPOCHREALTIME/[.,]/} - t0) / 100000 ))
kill -0 "$i" 2>/dev/null && ia=alive || ia=gone
c=$(cat "$d/clean" 2>/dev/null)
kill -KILL "$i" 2>/dev/null
echo "[$KT_GROUP_END_STATS] ignorer=$ia cleanup=[$c] stop=${dt}ds"   # stats: rounds, /proc scan time, KILL rounds (critic F13)
' _ "$LIB" "$TMP" 2>&1)"
dt="${out##*stop=}"; dt="${dt%ds}"
if [[ "$out" == *"] ignorer=gone cleanup=[done] stop="* && "$dt" -ge 29 && "$dt" -le 80 ]]; then
    kt_test_pass "$out (grace 3 s)"
else
    kt_test_fail "$out (want ignorer gone, cleanup done, stop 2.9-8 s)"
fi
fi   # kt_need_timeout

# launch L5.8: a member that outlives every KILL round — on the Git runtime a
# nested ktests.sh wedged at its start (spinning, acting on no cygwin signal;
# diag D10: 048's nested run, TERMed by its `timeout 120`) — became an orphan of
# its stopped run, the gate's STRAY `/usr/bin/bash`. The group end now gives
# such a survivor the Windows-side kill. Simulated on every platform: `kill`
# drops every signal but 0 to that member (a group signal reaches the others
# by pid); kt_proc_winkill is recorded and KILLs.
kt_test_start "kt_runner_group_end: a member that outlives every KILL round gets the Windows-side kill (kt_proc_winkill) [L5.8]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
elif ! kt_proc_init; then kt_test_pass "SKIP: no process table here ($KT_PROC_WHY): no members to hand over"
else
out="$("$KT_TIMEOUT" "${KT044_TFG[@]}" 40 bash -c '
source "$1/ktest.sh"
g="" D=""; trap "builtin kill -KILL -- -\$g \$D 2>/dev/null; exit 143" TERM INT HUP
d="$2/wk"; mkdir -p "$d"; rm -f "$d"/*
set -m
( sleep 15 & echo "$!" > "$d/deaf"; sleep 15 & wait ) < /dev/null &
g=$!
set +m
for (( k = 0; k < 100; k++ )); do [[ -s "$d/deaf" ]] && break; sleep 0.1; done
D=$(<"$d/deaf")
kill() {
    local s="$1" t m
    local -a o=()
    shift; [[ "${1:-}" == -- ]] && shift
    [[ "$s" == -0 ]] && { builtin kill -0 -- "$@"; return; }
    for t in "$@"; do
        if [[ "$t" == -* ]]; then
            kt_runner_group_members "${t#-}"
            for m in $REPLY; do [[ "$m" == "$D" ]] || o+=( "$m" ); done
        elif [[ "$t" != "$D" ]]; then
            o+=( "$t" )
        fi
    done
    (( ${#o[@]} )) || return 0
    builtin kill "$s" -- "${o[@]}"
}
kt_proc_winkill() { echo "$*" >> "$d/wk"; builtin kill -KILL -- "$@" 2>/dev/null; REPLY="$*=W"; return 0; }
kt_runner_group_stop "$g" 10
for (( k = 0; k < 30; k++ )); do builtin kill -0 -- "$D" 2>/dev/null || break; sleep 0.1; done
builtin kill -0 -- "$D" 2>/dev/null && da=alive || da=gone
builtin kill -KILL -- "$D" 2>/dev/null
echo "deaf=$D winkill=[$(cat "$d/wk" 2>/dev/null)] after=$da stats=[$KT_GROUP_END_STATS]"
' _ "$LIB" "$TMP" 2>&1)"
D="${out#deaf=}"; D="${D%% *}"
if [[ "$D" =~ ^[0-9]+$ && "$out" == *"winkill=[$D] after=gone"* && "$out" == *"winkill=[$D=W]]" ]]; then
    kt_test_pass "$out"
else
    kt_test_fail "$out (want: winkill called for the deaf member only, it is gone, stats name it)"
fi
fi   # kt_need_timeout

kt_test_start "a group's shell ignores SIGTTOU and SIGTTIN (a write to a tostop terminal does not stop it) [N1]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
out="$("$KT_TIMEOUT" "${KT044_TFG[@]}" 20 bash -c '
source "$1/ktest.sh"
set -m
( kt_runner_group_watchdog "" ""; trap -p TTOU TTIN ) < /dev/null &
p=$!
set +m
wait "$p"
' _ "$LIB" 2>&1)"
out="${out//$'\n'/ | }"
if [[ "$out" == *"'' SIGTTOU"* && "$out" == *"'' SIGTTIN"* ]]; then
    kt_test_pass "$out"
else
    kt_test_fail "trap -p TTOU TTIN in the group: [$out]"
fi
fi   # kt_need_timeout

# ---- N4: a watchdog that starts late cannot block on the FIFO --------------
# A copy of the runner whose watchdog child sleeps 2 s before it reads — it
# starts only after the runner has finished and closed its writer. (ktest.sh
# loads its parts from an exported KTESTS_LIB_DIR: the child must not see it.)
mkdir -p "$TMP/lib"
cp "$LIB"/*.sh "$TMP/lib/"
# no `sed -i` (BSD sed takes the script as the backup suffix; launch L2.1)
sed '/__kt_l/s/{ IFS= read/{ sleep 2; IFS= read/' "$TMP/lib/ktest_runner.sh" > "$TMP/lib/r.new" && mv -f "$TMP/lib/r.new" "$TMP/lib/ktest_runner.sh"
kt_test_start "a watchdog that starts after the runner closed its writer exits; no orphan [N4]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
elif ! grep -q '{ sleep 2; IFS= read' "$TMP/lib/ktest_runner.sh"; then
    kt_test_fail "could not inject the delay into the watchdog"
else
    rm -f "$TMP/n4.fifo" "$TMP/n4.wd"
    "$KT_TIMEOUT" "${KT044_TFG[@]}" 20 env -u KTESTS_LIB_DIR bash -c '
source "$1/ktest.sh"
fifo="$2/n4.fifo"
kt_runner_group_open "$fifo" || exit 4
fd=$REPLY
set -m
( kt_runner_group_watchdog "$fifo" "$fd"; printf "%s" "$!" > "$2/n4.wd" ) < /dev/null &
p=$!
set +m
wait "$p"
kt_runner_group_close "$fd"
' _ "$TMP/lib" "$TMP" >/dev/null 2>&1
    wd="$(cat "$TMP/n4.wd" 2>/dev/null)"
    # the delayed child needs 2 s; give it 6
    for (( i = 0; i < 60; i++ )); do [[ -n "$wd" ]] && kill -0 "$wd" 2>/dev/null || break; sleep 0.1; done
    alive=no; [[ -n "$wd" ]] && kill -0 "$wd" 2>/dev/null && alive=yes
    # a watchdog blocked in open() is woken by any opener of the FIFO; it then
    # reads EOF and ends its own (dead) group: never leave it behind
    if [[ "$alive" == yes && -p "$TMP/n4.fifo" ]]; then
        exec {kt044_w}<>"$TMP/n4.fifo"; exec {kt044_w}>&-
        for (( i = 0; i < 50; i++ )); do kill -0 "$wd" 2>/dev/null || break; sleep 0.1; done
    fi
    if [[ -n "$wd" && "$alive" == no ]]; then
        kt_test_pass "watchdog $wd gone"
    else
        kt_test_fail "watchdog '$wd' alive=$alive (blocked in the FIFO open)"
    fi
fi

# ---- N6: SIGTSTP (Ctrl-Z) pauses the whole run, SIGCONT resumes it ----------
# A suite of 3 files, each sleeping 2 s and then leaving a marker. TSTP to the
# ktests.sh pid (what Ctrl-Z sends to the terminal's foreground group): no
# marker may appear while it is stopped; CONT finishes the run normally.
mkdir -p "$TMP/tstp"
for n in 001 002 003; do
    printf '%s\n' "source \"$LIB/ktest.sh\"" \
        "kt_test_init \"Z$n\" \"\$(dirname \"\$0\")\"" \
        "kt_test_start \"z$n\"" \
        "echo \"\$BASHPID\" >> '$TMP/tstp.pids'; sleep 2; : > '$TMP/tstp.done.$n'" \
        "kt_test_pass \"z$n\"" > "$TMP/tstp/${n}_z.sh"
done
kt044_ndone() { local f n=0; for f in "$TMP"/tstp.done.*; do [[ -e "$f" ]] && n=$(( n + 1 )); done; printf '%s' "$n"; }
# kt044_tree PID — REPLY = "pid:state:pgid:argv0 …" of PID and its descendants
# (a hung run's evidence: which process is still stopped, and in which group)
declare -gA _KT044T_PP=() _KT044T_PG=() _KT044T_SID=() _KT044T_STATE=() _KT044T_RAW=() _KT044T_ST=() _KT044T_CMD=()
kt044_tree() {
    local p q c out="" grown=1
    local -A seen=( [$1]=1 )
    kt_proc_snapshot --cmd _KT044T_ || { REPLY="(no process table)"; return 0; }
    while (( grown )); do
        grown=0
        for p in "${!_KT044T_PP[@]}"; do
            [[ -z "${seen[$p]+x}" && -n "${seen[${_KT044T_PP[$p]}]+x}" ]] && { seen[$p]=1; grown=1; }
        done
    done
    for p in "${!seen[@]}"; do
        [[ -n "${_KT044T_PP[$p]+x}" ]] || continue
        kt_proc_state "$p"; q="$REPLY"
        c="${_KT044T_CMD[$p]%% *}"
        out+="$p:${q:-?}:${_KT044T_PG[$p]}:${c##*/} "
    done
    REPLY="${out% }"
}
# SIGTSTP ignored when this file started (inherited: a FreeBSD ssh session
# has TSTP/TTIN/TTOU ignored — launch L2.1): no shell below can trap it
# (never on cygwin: there the case must run and pass as it always did)
kt044_tstp_ign=0; [[ "$OSTYPE" != msys* && "$OSTYPE" != cygwin* && "$(trap -p TSTP)" == *"''"* ]] && kt044_tstp_ign=1
for mode in threaded single; do
    kt_test_start "$mode: TSTP to ktests.sh stops the run (no test file progresses), CONT resumes it to a normal end [N6]"
    if (( kt044_tstp_ign )); then
        kt_test_pass "skipped: SIGTSTP is ignored in this environment (inherited) - no trap can be set"
        continue
    fi
    rm -f "$TMP"/tstp.done.* "$TMP/tstp.pids"; mkdir -p "$TMP/tstp.tmp.$mode"
    TMPDIR="$TMP/tstp.tmp.$mode" bash "$LIB/ktests.sh" "$TMP/tstp" Z '/[0-9][0-9][0-9]_' -m "$mode" -w 3 > "$TMP/tstp.out.$mode" 2>&1 &
    rp=$!
    for (( i = 0; i < 300; i++ )); do [[ -s "$TMP/tstp.pids" ]] && break; sleep 0.1; done
    kill -TSTP "$rp"
    sleep 0.5
    d1="$(kt044_ndone)"
    sleep 3
    d2="$(kt044_ndone)"
    kt_proc_state "$rp"; st="$REPLY"   # ktest_proc.sh: /proc or ps (launch L2.1)
    kill -CONT "$rp"
    rc="" hung=""
    # the run must end on its own now; never leave it stopped or running
    for (( i = 0; i < 300; i++ )); do kill -0 "$rp" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$rp" 2>/dev/null; then
        # name it: a TERMed run's 143 alone read like a run that failed by itself
        kt044_tree "$rp"; hung=" | still running 30 s after the CONT, TERMed: [$REPLY]"
        kill -CONT "$rp" 2>/dev/null; kill -TERM "$rp" 2>/dev/null; rc=hung
    fi
    wait "$rp" 2>/dev/null; wrc=$?
    [[ "$rc" == hung ]] && rc="$wrc (hung)" || rc=$wrc
    d3="$(kt044_ndone)"
    tot="$(grep -a 'Total tests:' "$TMP/tstp.out.$mode" | tr -s ' ' | tr -d '\n')"
    if [[ "$d1" == "$d2" && "$st" == T && "$rc" == 0 && "$d3" == 3 && "$tot" == *"Total tests: 3"* ]]; then
        kt_test_pass "stopped (state $st, $d1 done while stopped), resumed: rc 0, 3 done"
    else
        kt_test_fail "$mode: done before/after the pause $d1/$d2, ktests.sh state '$st', rc=$rc, done at end $d3, [$tot]$hung"
    fi
done

# kt044_procs TEXT — REPLY = "pid:argv0 …" of the processes whose command line
# contains TEXT (no fork on /proc; the ps backend: one — launch L2.1)
kt044_procs() {
    local f p
    local -a a
    REPLY=""
    if kt_proc_init && [[ "$KT_PROC_BACKEND" == ps ]]; then
        kt_proc_snapshot --cmd _KT044_
        REPLY=""   # the snapshot used REPLY
        for p in "${!_KT044_CMD[@]}"; do
            [[ "$p" == "$$" || "$p" == "$BASHPID" ]] && continue
            f="${_KT044_CMD[$p]}"
            [[ "$f" == *"$1"* ]] && { f="${f%% *}"; REPLY+="$p:${f##*/} "; }
        done
        REPLY="${REPLY% }"
        return 0
    fi
    for f in /proc/[0-9]*; do
        p="${f#/proc/}"
        [[ "$p" == "$$" || "$p" == "$BASHPID" ]] && continue
        a=(); { mapfile -d '' -t a < "$f/cmdline"; } 2>/dev/null || continue
        [[ "${a[*]}" == *"$1"* ]] && REPLY+="$p:${a[0]##*/} "
    done
    REPLY="${REPLY% }"
}
declare -gA _KT044_PP=() _KT044_PG=() _KT044_SID=() _KT044_STATE=() _KT044_RAW=() _KT044_ST=() _KT044_CMD=()
# kt044_gone TEXT SECONDS — rc 0 once no process carries TEXT (polled 0.1 s)
kt044_gone() {
    local i
    for (( i = 0; i < $2 * 10; i++ )); do
        kt044_procs "$1"; [[ -z "$REPLY" ]] && return 0
        sleep 0.1
    done
    return 1
}

# ---- critic P3b F8: a test file's `timeout N cmd` leaves the run group -------
# GNU timeout puts itself and its command in a process group of their own, so
# a TERM to the run's (or the worker) group never reached them: a TERMed run
# left `timeout` and its command running. kt_runner_group_stop also ends the
# group's descendants outside it (the /proc ppid chain, start time checked).
for mode in threaded single; do
    kt_test_start "$mode: a TERMed run also ends a test file's \`timeout 60 sleep 50\` (timeout's own process group) [critic P3b F8]"
    if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"; continue; fi
    n="50.${$}${#mode}"
    d="$TMP/f8$mode"; mkdir -p "$d" "$TMP/f8tmp$mode"; rm -f "$d/pids"
    printf '%s\n' "source \"$LIB/ktest.sh\"" \
        "kt_test_init \"F8\" \"\$(dirname \"\$0\")\"" \
        'kt_test_start "f8"' \
        "$KT_TIMEOUT 60 sleep $n & echo \"\$!\" >> '$d/pids'; wait" \
        'kt_test_pass "f8"' > "$d/001_f.sh"
    TMPDIR="$TMP/f8tmp$mode" bash "$LIB/ktests.sh" "$d" F8 '/[0-9][0-9][0-9]_' -m "$mode" -w 2 > /dev/null 2>&1 &
    rp=$!
    for (( i = 0; i < 300; i++ )); do kt044_procs "sleep $n"; [[ "$REPLY" == *:sleep* ]] && break; sleep 0.1; done
    kt044_procs "$n"; before="$REPLY"
    kill -TERM "$rp" 2>/dev/null
    for (( i = 0; i < 150; i++ )); do kill -0 "$rp" 2>/dev/null || break; sleep 0.1; done
    rc=0; kill -0 "$rp" 2>/dev/null && rc=hung
    if [[ "$rc" == hung ]]; then kill -KILL "$rp" 2>/dev/null; else wait "$rp" 2>/dev/null; rc=$?; fi
    if kt044_gone "$n" 10; then left=""; else left="$REPLY"; fi
    kt044_procs "$n"; for p in $REPLY; do kill -KILL "${p%%:*}" 2>/dev/null; done
    if [[ "$before" == *:"$KT_TIMEOUT"*:sleep* || "$before" == *:sleep*:"$KT_TIMEOUT"* ]] && [[ "$rc" == 143 && -z "$left" ]]; then
        kt_test_pass "$mode: before [$before], rc $rc, nothing left"
    else
        kt_test_fail "$mode: before [$before] rc=$rc left=[$left]"
    fi
done

# ---- critic P3b F3: the watchdog ends a SIGKILLed run like a group stop -----
# A SIGKILLed ktests.sh runs no trap; the watchdog used to TERM its group once
# (no CONT, no KILL): a member that ignores TERM (or whose TERM was lost) ran
# on. Now it ends the group as kt_runner_group_stop does: TERM+CONT once, a
# fork-free wait, KILL after the grace (5 s for ktests.sh's group).
# Both watchdog backends (launch L5.9, KT_RUNNER_WATCH): the FIFO and the
# coproc pipe (the default on cygwin); no FIFO group on cygwin (it can wedge
# there for ever: the fifo case SKIPs, it is covered on Linux/macOS/BSD).
for be in fifo coproc; do
for mode in threaded single; do
    kt_test_start "$be/$mode: SIGKILL to ktests.sh — the watchdog KILLs a TERM-ignoring test process after its grace [critic P3b F3, L5.9]"
    if [[ "$be" == fifo && ( "$OSTYPE" == msys* || "$OSTYPE" == cygwin* ) ]]; then kt_test_pass "SKIP: the FIFO backend wedges on cygwin (L5.9); covered on Linux/macOS/BSD"; continue; fi
    n="40.${$}${#mode}${#be}"
    d="$TMP/f3$mode$be"; mkdir -p "$d" "$TMP/f3tmp$mode$be"
    printf '%s\n' "source \"$LIB/ktest.sh\"" \
        "kt_test_init \"F3\" \"\$(dirname \"\$0\")\"" \
        'kt_test_start "f3"' \
        "( trap '' TERM; exec sleep $n ) & wait" \
        'kt_test_pass "f3"' > "$d/001_f.sh"
    KT_RUNNER_WATCH=$be TMPDIR="$TMP/f3tmp$mode$be" bash "$LIB/ktests.sh" "$d" F3 '/[0-9][0-9][0-9]_' -m "$mode" -w 2 > /dev/null 2>&1 &
    rp=$!
    for (( i = 0; i < 300; i++ )); do kt044_procs "sleep $n"; [[ -n "$REPLY" ]] && break; sleep 0.1; done
    before="$REPLY"
    sleep 0.3
    t0=$SECONDS
    kill -KILL "$rp" 2>/dev/null; wait "$rp" 2>/dev/null
    left=""; kt044_gone "$n" 15 || left="$REPLY"   # the TERM-ignoring sleep
    kt044_gone "$d" 5 || left+=" $REPLY"     # the test file, the run's shells
    dt=$(( SECONDS - t0 ))
    kt044_procs "$d"; for p in $REPLY; do kill -KILL "${p%%:*}" 2>/dev/null; done
    kt044_procs "$n"; for p in $REPLY; do kill -KILL "${p%%:*}" 2>/dev/null; done
    if [[ -n "$before" && -z "${left// /}" ]]; then
        kt_test_pass "$be/$mode: [$before] gone ${dt}s after the SIGKILL"
    else
        kt_test_fail "$be/$mode: before [$before], still alive ${dt}s after the SIGKILL: [$left]"
    fi
done
done

# ---- critic P3b r2 N3: a tracked pid that was reused adopts no children -----
# cygwin pids wrap and are reused; kt_runner_group_scan adopts the children of
# a pid tracked in an earlier scan only while it is still the process recorded
# then (kt_runner_proc_same: start time, or the recorded process group). A
# reuse is simulated by a wrong record for a live process with a child.
kt_test_start "kt_runner_group_scan adopts a tracked pid's children only while it is the recorded process (a reused pid: dropped, children not adopted) [critic P3b r2 N3]"
if ! kt_need_timeout; then kt_test_pass "SKIP: $KT_TIMEOUT_WHY"
else
out="$("$KT_TIMEOUT" "${KT044_TFG[@]}" 60 bash -c '
source "$1/ktest.sh"
g=""; trap "kill -KILL -- -\$g -\$! 2>/dev/null; exit 143" TERM INT HUP
set -m
( sleep 9 & echo "$!" > "$2/n3.s"; wait ) < /dev/null &
g=$!
set +m
e=$(( SECONDS + 20 )); while [[ ! -s "$2/n3.s" ]] && (( SECONDS < e )); do sleep 0.05; done
s=$(<"$2/n3.s")
kt_runner_proc_start "$g"; real="$REPLY"
probe() {
    local __kt_gm=""
    local -A __kt_ds=()
    __kt_ds[$g]="$1"
    kt_runner_group_scan 999999 ""
    printf "%s/%s" "${__kt_ds[$s]+adopted}" "${__kt_ds[$g]+kept}"
}
same="$(probe "$real")"
reused="$(probe "1:1")"
kill -KILL -- "-$g" 2>/dev/null
echo "real=[$real] same=[$same] reused=[$reused]"
' _ "$LIB" "$TMP" 2>&1)"
if [[ "$out" == *"same=[adopted/kept] reused=[/]"* ]]; then
    kt_test_pass "$out"
else
    kt_test_fail "$out (want same=[adopted/kept] reused=[/])"
fi
fi   # kt_need_timeout

# ---- a TERMed run lets every test file's cleanup finish (P3b rs probe) -----
# Each file: an EXIT trap that takes 0.8 s (fork-free) and writes a marker,
# `trap 'exit 143' TERM` (the usual pattern), a child `sleep 20`. A TERM to the
# runner pid must reach each file ONCE: a second TERM arriving inside its EXIT
# trap exits bash at once and the marker never appears. In threaded mode the
# outer stop (ktests.sh) TERMed the worker group's processes as its own
# descendants AND the run's shell TERMed them again as its group.
# A failure names the files whose EXIT trap began (cs.NNN, written first in
# the trap) and the runner's exit time after the TERM: a cleanup that began
# and has no marker was cut short (a second TERM, or the KILL after a grace);
# one that never began never got its TERM (windows-latest git-bash, run
# 41016489197: `cleanups done 1 of 2`, nothing more known).
for mode in threaded single; do
    want=2; [[ "$mode" == single ]] && want=1
    kt_test_start "$mode: TERM to the runner pid — every running test file's 0.8 s EXIT cleanup completes, nothing is left [P3b rs]"
    d="$TMP/cl$mode"; x="$TMP/clx$mode"; rm -rf "$x"; mkdir -p "$d" "$x/tmp"
    for k in 001 002; do
        printf '%s\n' "source \"$LIB/ktest.sh\"" \
            "kt_test_init \"C$k\" \"\$(dirname \"\$0\")\"" \
            'kt_test_start "c"' \
            "trap 'echo began > \"$x/cs.$k\"; if [[ -c /dev/ptmx ]] && exec {w}<>/dev/ptmx; then read -t 0.8 -u \$w _; else sleep 0.8; fi; echo done > \"$x/clean.$k\"' EXIT; trap 'exit 143' TERM" \
            "echo \$BASHPID > '$x/up.$k'; sleep 20 & wait" \
            'kt_test_pass "c"' > "$d/${k}_c.sh"
    done
    TMPDIR="$x/tmp" bash "$LIB/ktests.sh" "$d" CL '/[0-9][0-9][0-9]_' -m "$mode" -w 2 > /dev/null 2>&1 &
    rp=$!
    for (( i = 0; i < 300; i++ )); do n=0; for f in "$x"/up.*; do [[ -e "$f" ]] && n=$(( n + 1 )); done; (( n >= want )) && break; sleep 0.1; done
    up=$n
    sleep 0.5
    t0="${EPOCHREALTIME/[.,]/}"
    kill -TERM "$rp" 2>/dev/null
    for (( i = 0; i < 150; i++ )); do kill -0 "$rp" 2>/dev/null || break; sleep 0.1; done
    tx=$(( (${EPOCHREALTIME/[.,]/} - t0) / 1000 ))
    rc=0; kill -0 "$rp" 2>/dev/null && rc=hung
    if [[ "$rc" == hung ]]; then kill -KILL "$rp" 2>/dev/null; else wait "$rp" 2>/dev/null; rc=$?; fi
    nc=0; for f in "$x"/clean.*; do [[ -e "$f" ]] && nc=$(( nc + 1 )); done
    left=""; kt044_gone "$d" 10 || left="$REPLY"
    kt044_procs "$d"; for p in $REPLY; do kill -KILL "${p%%:*}" 2>/dev/null; done
    tmpl="$(ls -A "$x/tmp" 2>/dev/null | tr '\n' ' ')"
    if [[ "$up" == "$want" && "$nc" == "$want" && "$rc" == 143 && -z "$left" && -z "$tmpl" ]]; then
        kt_test_pass "$mode: $nc of $up cleanups done, rc 143, nothing left, TMPDIR empty"
    else
        began=""; for f in "$x"/cs.*; do [[ -e "$f" ]] && began+="${f##*.} "; done
        done_=""; for f in "$x"/clean.*; do [[ -e "$f" ]] && done_+="${f##*.} "; done
        kt_test_fail "$mode: cleanups done $nc of $up (want $want), rc=$rc left=[$left] TMPDIR=[$tmpl] began=[${began% }] done=[${done_% }] exit ${tx}ms after TERM"
    fi
done

kt_test_log "044_GroupStopWatchdog.sh completed"
