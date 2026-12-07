# a partial log in its HOME (the runner's per-file folder), then a forked
# `sleep` far beyond the small --timeout the tests give (bounded: 25 s) — the
# gate's hang dump must name this file as running, list the sleep and show the
# log's tail (ktests 061)
source "$KTEST_SOURCE_PATH"
kt_test_init "GfxHangdumpSleeper" "$KT_TESTS_DIR" "$@"
kt_test_start "sleeper"
printf 'gfx-hangdump: partial line one\ngfx-hangdump: about to sleep\n' > "$HOME/sleeper.log"
sleep 25
kt_test_pass "sleep ended by itself"
