#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <KageMobileKit binary or its dSYM DWARF file> <folder holding the static library frameworks it links>" >&2
  exit 64
fi
binary="$1"
products="$2"
[ -f "$binary" ] || { echo "error: no binary at $binary" >&2; exit 1; }

present="$(mktemp)"
missing="$(mktemp)"
trap 'rm -f "$present" "$missing"' EXIT
nm "$binary" | awk '{print $NF}' | sort -u >"$present"

libraries=0
records=0
for framework in "$products"/*.framework; do
  archive="$framework/$(basename "$framework" .framework)"
  file "$archive" 2>/dev/null | grep -q 'ar archive' || continue
  libraries=$((libraries + 1))
  defined="$(nm -m "$archive" 2>/dev/null | grep -v '(undefined)' | grep -E '\(__TEXT,[^)]*\) .*Mc$' | awk '{print $NF}' | sort -u)"
  [ -n "$defined" ] || continue
  records=$((records + $(printf '%s\n' "$defined" | wc -l)))
  printf '%s\n' "$defined" | comm -23 - "$present" | while read -r symbol; do
    echo "$(basename "$framework" .framework): $(xcrun swift-demangle -compact "$symbol")"
  done >>"$missing"
done

if [ "$libraries" -eq 0 ] || [ "$records" -eq 0 ]; then
  echo "error: found no static library with conformance records in $products" >&2
  exit 1
fi
if [ -s "$missing" ]; then
  cat "$missing"
  echo "error: KageMobileKit lacks $(wc -l <"$missing" | tr -d ' ') of the $records conformance records its $libraries static libraries define; the app would fail at run time where it needs one" >&2
  exit 1
fi
echo "KageMobileKit carries all $records conformance records of $libraries static libraries."
