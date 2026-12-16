#!/bin/sh
# Runs zmx's own tests with patches/zmx applied, on a copy of the pinned source.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
zig="$(cd "$root" && mise which zig)"
DEVELOPER_DIR="$("$root/scripts/select-developer-dir.sh")"
export DEVELOPER_DIR
copy="$(mktemp -d)"
trap '/bin/rm -rf "$copy"' EXIT INT TERM
git -C "$root/ThirdParty/zmx" archive HEAD | tar -x -C "$copy"
for patch in "$root"/patches/zmx/*.patch; do
  (cd "$copy" && patch -s -p1 < "$patch")
done
cd "$copy"
status=0
"$zig" build test -Dtarget="$(uname -m | sed s/arm64/aarch64/)-macos" --summary all \
  --global-cache-dir "$root/.build/zmx/.zig-global-cache" >out.log 2>&1 || status=$?
grep -E "is no key|is taken for a key|error:|Build Summary" out.log || tail -n 40 out.log
exit "$status"
