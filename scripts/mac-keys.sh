#!/usr/bin/env bash
set -euo pipefail

srcroot="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash "${srcroot}/scripts/build-ghostty-vt.sh"
ghostty="${srcroot}/.build/ghostty-vt/ghostty-vt.xcframework/macos-arm64_x86_64"
folder="$(mktemp -d)"
trap 'rm -rf "${folder}"' EXIT
xcrun swiftc "${srcroot}/scripts/mac-keys.swift" -module-name MacKeys \
  -I "${ghostty}/Headers" "${ghostty}/libghostty-vt.a" -lc++ -o "${folder}/mac-keys"
"${folder}/mac-keys" >"${srcroot}/ios/KageMobileTests/Support/mac-keys.tsv"
