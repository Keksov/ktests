#!/usr/bin/env bash
# gate fixture "hungstart" (ktests/tests/gate_fixtures) - a suite whose second
# file hangs at its start (fakebash.in): what the start guard of the runner
# looks like from the gate. mkroot.sh copies this dir to ROOT/ID/tests.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
__gfx_d="$SCRIPT_DIR"; while [[ "$__gfx_d" == */* && ! -f "$__gfx_d/ktests/ktests.sh" ]]; do __gfx_d="${__gfx_d%/*}"; done
export GFX_BASH="$BASH" KT_START_LIMIT=10
{ printf '#!%s\n' "$BASH"; cat "$SCRIPT_DIR/fakebash.in"; } > "$SCRIPT_DIR/fakebash"
chmod +x "$SCRIPT_DIR/fakebash"
set -- "$SCRIPT_DIR" "gate fixture hungstart" "$@"
BASH="$SCRIPT_DIR/fakebash"
source "$__gfx_d/ktests/ktests.sh"
