#!/usr/bin/env bash
set -euo pipefail

srcroot="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${srcroot}"

DEVELOPER_DIR="$("${srcroot}/scripts/select-developer-dir.sh")"
export DEVELOPER_DIR

archive="${srcroot}/build/KageMobile.xcarchive"
derived_data="${srcroot}/.build/DerivedData-ios-archive"
project="${srcroot}/ios/KageMobile.xcodeproj/project.pbxproj"

if [ ! -d "${srcroot}/.build/ghostty-vt/ghostty-vt.xcframework" ]; then
  bash "${srcroot}/scripts/build-ghostty-vt.sh"
fi

if [ ! -d "${srcroot}/ios/Tuist/.build/checkouts" ]; then
  (cd "${srcroot}/ios" && mise exec -- tuist install)
fi

project_inputs=(ios/Project.swift ios/Tuist.swift ios/Tuist/Package.swift ios/Assets.xcassets ios/KageMobile)
if [ ! -f "${project}" ] || [ -n "$(find "${project_inputs[@]}" -newer "${project}" -print -quit)" ]; then
  (cd "${srcroot}/ios" && mise exec -- tuist generate --no-open)
fi

rm -rf "${archive}"
build_setting=()
if [ -n "${BUILD:-}" ]; then
  build_setting=("CURRENT_PROJECT_VERSION=${BUILD}")
fi

(
  cd "${srcroot}/ios"
  bash -o pipefail -c 'xcodebuild archive -workspace KageMobile.xcworkspace -scheme KageMobile -configuration Release -destination generic/platform=iOS -archivePath "$0" -derivedDataPath "$1" -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO "${@:2}" 2>&1 | { mise exec -- xcbeautify --quiet --disable-logging || cat; }' "${archive}" "${derived_data}" "${build_setting[@]}"
)

[ -d "${archive}" ] || { echo "error: no archive was made" >&2; exit 1; }
bash "${srcroot}/scripts/check-ios-conformance-records.sh" \
  "${archive}/dSYMs/KageMobileKit.framework.dSYM/Contents/Resources/DWARF/KageMobileKit" \
  "${derived_data}/Build/Intermediates.noindex/ArchiveIntermediates/KageMobile/BuildProductsPath/Release-iphoneos"
echo "${archive}"
