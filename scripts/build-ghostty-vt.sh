#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script_path="${script_dir}/$(basename "${BASH_SOURCE[0]}")"
srcroot="${SRCROOT:-$(cd "${script_dir}/.." && pwd)}"
ghostty_dir="${srcroot}/ThirdParty/ghostty"
build_root="${GHOSTTY_VT_BUILD_ROOT:-${srcroot}/.build/ghostty-vt}"
source_dir="${build_root}/source"
xcframework_path="${build_root}/ghostty-vt.xcframework"
fingerprint_path="${build_root}/fingerprint"

DEVELOPER_DIR="$("${srcroot}/scripts/select-developer-dir.sh")"
export DEVELOPER_DIR

[ -f "${ghostty_dir}/build.zig" ] || git -C "${srcroot}" submodule update --init -- ThirdParty/ghostty
pin="$(git -C "${ghostty_dir}" rev-parse HEAD)"
fingerprint="$(
  {
    echo "${pin}"
    shasum -a 256 <"${script_path}"
    shasum -a 256 <"${srcroot}/mise.toml"
  } | shasum -a 256 | awk '{print $1}'
)"

if [ -d "${xcframework_path}" ] && [ "$(cat "${fingerprint_path}" 2>/dev/null)" = "${fingerprint}" ]; then
  exit 0
fi

rm -rf "${source_dir}" "${xcframework_path}" "${fingerprint_path}"
mkdir -p "${source_dir}"
git -C "${ghostty_dir}" archive "${pin}" | tar -x -C "${source_dir}"
(
  cd "${source_dir}"
  MISE_TRUSTED_CONFIG_PATHS="${srcroot}" mise exec -C "${srcroot}" -- sh -c 'cd "$1" && shift && exec zig build "$@"' sh "${source_dir}" \
    -Demit-lib-vt -Demit-xcframework -Doptimize=ReleaseFast --prefix "${build_root}/out" \
    --cache-dir "${build_root}/.zig-cache" --global-cache-dir "${srcroot}/.build/ghostty/.zig-global-cache"
)
mv "${build_root}/out/lib/ghostty-vt.xcframework" "${xcframework_path}"
rm -rf "${source_dir}" "${build_root}/out"
printf '%s\n' "${fingerprint}" >"${fingerprint_path}"
