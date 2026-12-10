#!/usr/bin/env bash
# ktests read audit R1, repro for the riskiest B site: ktest_runner.sh:197
# kt_runner_scan_capture. A test prints a line that ends in a Latin-1 byte
# (0xE9), then a file-scope bash fatal diagnostic aborts one command. On bash
# 5.1/5.2 under the runner's LC_ALL=C.UTF-8 pin the two lines merge, the
# diagnostic regex (anchored at ^) misses it, and the file is a PASS with a
# silently lower total. 002 is the ASCII control (always FAIL, as it should).
# Run from the kbool root:  bash ktests/docs/dev/read-audit/repro/runner_diag.sh
# Ends in a few seconds; everything lives in one mktemp dir, removed at exit.
root="$PWD"
[[ -f "$root/ktests/ktests.sh" ]] || { echo "run from the kbool root"; exit 2; }
w="$(mktemp -d "${TMPDIR:-/tmp}/kt_ra_diag.XXXXXX")" || exit 2
trap 'rm -rf -- "$w"' EXIT
mkdir -p "$w/t"
# mkfx FILE LINE — LINE is printed right before the aborted command
mkfx() {
    {
        printf '%s\n' 'kt_test_init "RaFx" "$(dirname "$0")"' \
            'kt_test_start "one"; kt_test_pass "one"'
        printf 'echo "data: %s"\n' "$2"
        printf '%s\n' 'echo "$(( 1 / 0 ))"' \
            'kt_test_start "two"; kt_test_pass "two"' \
            'kt_test_start "three"; kt_test_pass "three"'
    } > "$w/t/$1"
}
mkfx 001_LatinDiag.sh "caf"$'\xe9'
mkfx 002_AsciiDiag.sh "cafe"
# control: the Latin-1 line is the file's LAST output, so it merges with the
# END marker line; the marker is found by a substring match: a plain PASS
printf '%s\n' 'kt_test_init "RaFx" "$(dirname "$0")"' 'kt_test_start "one"; kt_test_pass "one"' \
    "echo \"data: caf"$'\xe9'"\"" > "$w/t/003_LatinLast.sh"
echo "bash $BASH_VERSION  (want: 001 and 002 each 4 total, 3 passed, 1 failed - the abort is a FAIL; 003 1/1 PASS)"
echo "  (correct: single/threaded \"9 7 2 1\" failed 001 002; alone \"4 3 1 1\" failed 001)"
for mode in single threaded alone; do
    case $mode in
        alone) set -- "/001_" -m single ;;   # 001 by itself: the whole run's verdict
        *) set -- -m "$mode" -w 2 ;;
    esac
    KT_SUMMARY_FILE="$w/sum.$mode" "$BASH" "$root/ktests/ktests.sh" "$w/t" "ra" "$@" \
        > "$w/out.$mode" 2>&1 </dev/null
    rc=$?
    l1=""; files=""
    { IFS= read -r l1; while IFS= read -r x; do files+=" ${x#file }"; done; } < "$w/sum.$mode"
    printf '  %-8s rc=%s  summary "%s"  failed files:%s\n' "$mode" "$rc" "$l1" "${files:- none}"
    grep -a 'source aborted' "$w/out.$mode" | sed 's/\x1b\[[0-9;]*m//g; s/^/      /'
done
