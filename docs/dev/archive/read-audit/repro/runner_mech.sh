#!/usr/bin/env bash
# ktests read audit R1, the other B sites, each through the real function
# (sourced; nothing is run as a suite). Locale: LC_ALL=C.UTF-8, as the runner
# pins it (ktest.sh) and as a CI gate inherits it (LANG=C.UTF-8).
# Run from the kbool root:  bash ktests/docs/dev/read-audit/repro/runner_mech.sh
# Ends in about a second; one mktemp dir, removed at exit.
root="$PWD"
[[ -f "$root/ktests/ktest.sh" ]] || { echo "run from the kbool root"; exit 2; }
w="$(mktemp -d "${TMPDIR:-/tmp}/kt_ra_mech.XXXXXX")" || exit 2
trap 'rm -rf -- "$w"' EXIT
L=$'\xe9'
echo "bash $BASH_VERSION"
# (1)-(3): the runner library (sourcing ktest.sh pins LC_ALL=C.UTF-8)
"$BASH" -c '
    source "$1/ktests/ktest.sh"
    L=$'"'"'\xe9'"'"'
    out="[PASS] one"$'"'"'\n'"'"'"data: caf$L"$'"'"'\n'"'"'"[WARN] fixture dir left behind"$'"'"'\n'"'"'"__COUNTS__:1:1:0"
    VERBOSITY=error
    shown="$(kt_runner_filter_output "$out" "__COUNTS__:1:1:0" 0)"
    if [[ "$shown" == *"[WARN] fixture"* ]]; then r=shown; else r=HIDDEN; fi
    printf "  (1) ktest_runner.sh:1301 filter_output, a passing file: the [WARN] line is %s (want shown)\n" "$r"
    out="data: caf$L"$'"'"'\n'"'"'"__COUNTS__:9:9:0"$'"'"'\n'"'"'"tail"
    c="$(kt_runner_find_last_counts_line "$out")"
    printf "  (2) ktest_runner.sh:128 find_last_counts_line: [%s] (want [__COUNTS__:9:9:0])\n" "$c"
    out="nested: caf$L"$'"'"'\n'"'"'"__COUNTS__:2:2:0"$'"'"'\n'"'"'"after"
    p="$(kt_runner_print_output_without_counts "$out")"
    if [[ "$p" == *__COUNTS__* ]]; then r=PRINTED; else r=dropped; fi
    printf "  (3) ktest_runner.sh:162 print_output_without_counts: a counts line is %s (want dropped)\n" "$r"
' _ "$root"
# (4): gate --changed, the kcl unit index (gate.sh:606)
mkdir -p "$w/kcl/aa" "$w/kcl/bb"
printf '%s\n' 'kk.unit AA' "kk.uses tpipe   # v${L}rifi${L}" > "$w/kcl/aa/aa.sh"
printf '%s\n' 'kk.unit BB' > "$w/kcl/bb/bb.sh"
LC_ALL=C.UTF-8 "$BASH" -c '
    source "$1/ktests/tools/gate.sh"
    _KT_GATE_ROOT="$2" _KT_GATE_CHG_TMP="$2/chg.tmp"
    _kt_gate_chg_index
    printf "  (4) gate.sh:606 _kt_gate_chg_index: units indexed: %s (want AA BB)\n" "$(printf "%s\n" "${!_KT_GATE_U_FILE[@]}" | sort | tr "\n" " ")"
' _ "$root" "$w"
# (5): gate hang.txt rows (gate.sh:2564/2573), the exact statement, section 1.3
LC_ALL=C.UTF-8 "$BASH" -c '
    L=$'"'"'\xe9'"'"'
    row="1|12s|bash 001_x.sh caf$L"
    IFS="|" read -r n el c <<< "$row"
    printf "  (5) gate.sh:2564 hang row split: rc=%s c=%q (want rc=0, no LF)\n" "$?" "$c"
'
