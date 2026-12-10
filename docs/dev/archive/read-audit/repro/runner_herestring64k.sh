#!/usr/bin/env bash
# ktests read audit R1, side finding (not a locale bug): the runner's capture
# scans read the captured output through a here-string
# (`done <<< "${output%$'\n'}"`, ktest_runner.sh:133/171/212, and :1322).
# A here-string payload of 65537..65664 bytes hangs bash on Git-bash /
# Cygwin / MSYS2 (memory note herestring-64k-hang). Each probe runs in a
# disposable child bash under timeout(1): rc 124 = the scan hung.
# DO NOT run on MSYS2 (a hang there can outlive timeout). Cygwin / Git-bash /
# Linux only. On Git-bash the KILLed ktests.sh of the last rows survived as a
# Windows process (invisible to strays.sh; 2026-12-10): after a run, check
# `pwsh -NoProfile -File ktests/tools/strays_win.ps1 -All` and stop it by pid.
# Run from the kbool root:
#   bash ktests/docs/dev/read-audit/repro/runner_herestring64k.sh
# About 10 s per hanging row.
root="$PWD"
[[ -f "$root/ktests/ktest.sh" ]] || { echo "run from the kbool root"; exit 2; }
echo "bash $BASH_VERSION"
for n in 65000 65600 70000; do
    timeout -k 2 8 "$BASH" -c '
        source "$1/ktests/ktest.sh"
        line="[PASS] 0123456789012345678901234567890123456789012345678901234567890123456789"
        s=""
        while (( ${#s} + ${#line} + 1 < $2 - 20 )); do s+="$line"$'"'"'\n'"'"'; done
        s+="__COUNTS__:1:1:0"
        while (( ${#s} < $2 )); do s="x$s"; done
        kt_runner_scan_capture "$s" "" && printf "%s" "$_kt_scan_counts" > /dev/null
    ' _ "$root" "$n" </dev/null >/dev/null 2>&1
    rc=$?
    case $rc in 0) v=ok ;; 124|137) v=HANG ;; *) v="rc $rc" ;; esac
    printf '  output %6d bytes (here-string payload %6d): %s\n' "$n" $(( n + 1 )) "$v"
done
# the real runner: a test file that prints ~65.5 KB (its capture, with the END
# marker and the two counts lines, lands in the band); ktests.sh under timeout
w="$(mktemp -d "${TMPDIR:-/tmp}/kt_ra_64k.XXXXXX")" || exit 2
trap 'rm -rf -- "$w"' EXIT
mkdir -p "$w/t"
for p in 60000 65500; do
    printf '%s\n' 'kt_test_init "RaBig" "$(dirname "$0")"' 'kt_test_start "a"; kt_test_pass "a"' \
        "printf -v s '%*s' $p ''; printf '%s\n' \"\${s// /x}\"" > "$w/t/001_Big.sh"
    timeout -k 3 20 "$BASH" "$root/ktests/ktests.sh" "$w/t" "ra64k" -m single </dev/null >/dev/null 2>&1
    rc=$?
    case $rc in 0) v="ok (rc 0)" ;; 124|137) v="HANG (killed by timeout, rc $rc)" ;; *) v="rc $rc" ;; esac
    printf '  ktests.sh, a test printing %d bytes: %s\n' "$p" "$v"
done
