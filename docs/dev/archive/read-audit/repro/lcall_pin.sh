#!/usr/bin/env bash
# ktests read audit R1, card item 3: the LC_ALL=C.UTF-8 pin (ktest.sh:42) and
# the LC_ALL prefixes / local of ktests under a readonly and a rejected LC_ALL.
# Each probe is a fresh child bash; stderr is shown inline ("err:").
# Run from the kbool root:  bash ktests/docs/dev/read-audit/repro/lcall_pin.sh
root="$PWD"
[[ -f "$root/ktests/ktest.sh" ]] || { echo "run from the kbool root"; exit 2; }
echo "bash $BASH_VERSION"
probe() {   # LABEL SCRIPT [ENV...]
    local lab="$1" sc="$2" o e
    shift 2
    e="$(env "$@" "$BASH" -c "$sc" _ "$root" 2>&1 >/dev/null)"
    o="$(env "$@" "$BASH" -c "$sc" _ "$root" 2>/dev/null)"
    printf '  %-34s %s\n' "$lab" "$o"
    [[ -n "$e" ]] && printf '  %-34s err: %s\n' "" "${e//$'\n'/ | }"
}
E='e=$'"'"'\303\251'"'"
# (1) the pin itself
probe "pin, normal" "$E"'; source "$1/ktests/ktest.sh"; echo "rc=$? LC_ALL=$LC_ALL len(e)=${#e} init=$(type -t kt_test_init)"'
probe "pin under readonly LC_ALL=C.UTF-8" "$E"'; readonly LC_ALL=C.UTF-8; source "$1/ktests/ktest.sh"; echo "rc=$? LC_ALL=$LC_ALL len(e)=${#e} init=$(type -t kt_test_init)"'
probe "pin under readonly LC_ALL=C" "$E"'; readonly LC_ALL=C; source "$1/ktests/ktest.sh"; echo "rc=$? LC_ALL=$LC_ALL len(e)=${#e} init=$(type -t kt_test_init)"'
probe "pin under set -e + readonly" "$E"'; set -e; readonly LC_ALL=C; source "$1/ktests/ktest.sh"; echo "reached: LC_ALL=$LC_ALL"'
# (2) what the pin does where C.UTF-8 does not exist (simulated with a
#     rejected name in the same export form): the shell, then a child bash
probe "rejected name, export at top level" "$E"'; export LC_ALL=xx_YY.UTF-8; echo "len(e)=${#e}"; "$BASH" -c '"'"'echo child-ran'"'"'' LANG=C.UTF-8
# (3) the prefix forms ktest_proc.sh / gate.sh use (external command, $( exec ))
probe "prefix on external, readonly" 'readonly LC_ALL=C.UTF-8; LC_ALL=C "$(type -P true)" 2>/dev/null; echo "rc=$?"'
probe "\$(LC_ALL=C exec ...), readonly" 'readonly LC_ALL=C.UTF-8; o="$(LC_ALL=C exec "$(type -P echo)" hi 2>/dev/null)"; echo "o=$o"'
probe "prefix on external, rejected" "$E"'; export LC_ALL=xx_YY.UTF-8 2>/dev/null; LC_ALL=C "$(type -P true)"; echo "rc=$? len(e)=${#e}"' LANG=C.UTF-8
probe "\$(LC_ALL=C exec ...), rejected" "$E"'; export LC_ALL=xx_YY.UTF-8 2>/dev/null; o="$(LC_ALL=C exec "$(type -P echo)" hi)"; echo "o=$o len(e)=${#e}"' LANG=C.UTF-8
# (4) gate.sh:1527 shape: `local LC_ALL=C` in a function; the gate is a fresh
#     process, so only an environment LC_ALL applies (rejected at start)
probe "local LC_ALL=C, env rejected" "$E"'; f() { local LC_ALL=C; :; }; f; f; echo "len(e)=${#e}"' LC_ALL=xx_YY.UTF-8
