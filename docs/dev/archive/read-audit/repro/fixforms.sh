#!/usr/bin/env bash
# ktests read audit R1: the proposed fix forms, checked on the bug's input
# (a line ending in a lone lead byte 0xE9, then more lines, one blank) under
# LC_ALL=C.UTF-8. Run from anywhere:
#   bash ktests/docs/dev/read-audit/repro/fixforms.sh
export LC_ALL=C.UTF-8
L=$'\xe9'
s="data: caf$L"$'\n'"__COUNTS__:1:1:0"$'\n\n'"tail caf$L"
show() { local n=$1; shift; printf '  %-44s n=%s' "$n" "$#"; printf ' %q' "$@"; printf '\n'; }
echo "bash $BASH_VERSION"
a=(); while IFS= read -r x || [[ -n $x ]]; do a+=( "$x" ); done <<< "$s"
show "today: while IFS= read -r (want 4)" "${a[@]}"
f() { local -; set -f; local IFS=$'\n'; a=( $s ); }; f
show "word split, set -f, IFS=LF (blank dropped: 3)" "${a[@]}"
mapfile -t a <<< "$s"
show "mapfile -t <<< (want 4)" "${a[@]}"
mapfile -t a < <(printf '%s\n' "$s")
show "mapfile -t < <(printf) (want 4)" "${a[@]}"
IFS='|' read -r n el c <<< "1|2s|cmd caf$L"; c=${c%$'\n'}
show "hang row: read, then c=\${c%LF} (want no LF)" "$c"
