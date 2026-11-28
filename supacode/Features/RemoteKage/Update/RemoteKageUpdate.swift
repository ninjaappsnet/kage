import Foundation
import SupacodeSettingsShared

/// Why a host's Kage couldn't be updated.
nonisolated struct RemoteKageUpdateError: LocalizedError, Equatable, Sendable {
  var message: String
  var errorDescription: String? { message }
}

/// Updates a remote host's Kage to this Mac's version over plain ssh, so it
/// works on any host, however old its Kage. One POSIX script on the host
/// downloads the GitHub release zip, and installs it only when it matches the
/// release checksum, is the version asked for, its signature verifies, it is
/// signed by the same developer (Team ID) as the installed Kage, and Gatekeeper
/// accepts it. It then quits the host's Kage (SIGTERM; zmx sessions run on),
/// waits for macOS to finish tearing it down, swaps the app, starts it again
/// and, if the new one doesn't start, puts the previous one back.
nonisolated enum RemoteKageUpdate {
  static let repository = "ninjaappsnet/kage"
  static let installPath = "/Applications/Kage.app"
  static let scriptName = "kage-update"

  static func releaseAssetURL(version: String, asset: String) -> String {
    "https://github.com/\(repository)/releases/download/v\(version)/\(asset)"
  }

  static func components(_ version: String) -> [Int]? {
    let parts = version.split(separator: ".").map { Int($0) }
    guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
    return parts.compactMap { $0 }
  }

  static func isNewer(_ candidate: String, than current: String) -> Bool {
    guard let lhs = components(candidate), let rhs = components(current) else { return false }
    for index in 0..<max(lhs.count, rhs.count) {
      let left = index < lhs.count ? lhs[index] : 0
      let right = index < rhs.count ? rhs[index] : 0
      if left != right { return left > right }
    }
    return false
  }

  /// The version to offer a host: this Mac's, when the host runs an older one
  /// or is too old to report it. Nothing for a host that can't be reached.
  static func offer(
    hostVersion: String?,
    hostStatus: RemoteKageFeature.HostStatus?,
    localVersion: String
  ) -> String? {
    guard components(localVersion) != nil else { return nil }
    switch hostStatus {
    case .needsUpdate:
      return localVersion
    case .online, .kageNotRunning:
      guard let hostVersion, isNewer(localVersion, than: hostVersion) else { return nil }
      return localVersion
    case .connecting, .offline, nil:
      return nil
    }
  }

  static let script = #"""
    set -u
    version=$1
    zip_url=$2
    sums_url=$3
    app=$4
    relaunch=$5
    fail() { printf 'KAGE_UPDATE_ERROR\t%s\n' "$*"; exit 1; }
    [ -d "$app" ] || fail "Kage isn't installed at $app."
    dir=$(dirname "$app")
    [ -w "$dir" ] || fail "Can't write to $dir."
    work=$(mktemp -d "${TMPDIR:-/tmp}/kage-update.XXXXXX") || fail "Couldn't make a temporary folder."
    trap 'rm -rf "$work"' EXIT
    fetch() { curl -fsSL --retry 2 --connect-timeout 20 --max-time 480 -o "$1" "$2"; }
    fetch "$work/Kage.app.zip" "$zip_url" || fail "Couldn't download Kage $version."
    fetch "$work/checksums.json" "$sums_url" || fail "Couldn't download the release checksums."
    pattern='s/.*"Kage\.app\.zip":{"sha256":"\([0-9a-f]*\)".*/\1/p'
    expected=$(tr -d ' \t\r\n' < "$work/checksums.json" | sed -n "$pattern")
    [ -n "$expected" ] || fail "The release checksums don't list Kage.app.zip."
    actual=$(shasum -a 256 "$work/Kage.app.zip" | cut -d' ' -f1)
    [ "$actual" = "$expected" ] || fail "The download doesn't match the release checksum."
    mkdir "$work/new" && ditto -x -k "$work/Kage.app.zip" "$work/new" || fail "Couldn't unpack the download."
    new="$work/new/Kage.app"
    [ -d "$new" ] || fail "The download holds no Kage.app."
    got=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$new/Contents/Info.plist" 2>/dev/null)
    [ "$got" = "$version" ] || fail "The download is Kage $got, not $version."
    codesign --verify --deep --strict "$new" >/dev/null 2>&1 || fail "The new Kage's signature doesn't verify."
    team_of() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
    new_team=$(team_of "$new")
    old_team=$(team_of "$app")
    case "$new_team" in ''|'not set') fail "The new Kage has no developer signature." ;; esac
    [ "$new_team" = "$old_team" ] || fail "The new Kage isn't signed by the same developer as the installed one."
    spctl -a -t exec "$new" >/dev/null 2>&1 || fail "Gatekeeper doesn't accept the new Kage."
    bin="$app/Contents/MacOS/Kage"
    running() {
      for p in $(pgrep -x Kage); do
        [ "$(ps -o comm= -p "$p")" = "$bin" ] && echo "$p"
      done
    }
    pids=$(running)
    if [ -n "$pids" ]; then
      kill -TERM $pids 2>/dev/null
      n=0
      while [ -n "$(running)" ]; do
        n=$((n + 1))
        [ "$n" -le 30 ] || fail "Kage on this Mac didn't quit; nothing was changed."
        sleep 1
      done
      # Let macOS finish tearing Kage down before the bundle moves: moving it
      # within about half a second of Kage exiting gets every zmx daemon Kage
      # started SIGTERMed, so every terminal session is lost (seen on macOS
      # 27.2; a 0.5 s pause was already safe, none never was).
      sleep 5
    fi
    # Beside the install, not in $work: if this script dies midway the previous app is still there.
    old="$dir/.Kage.previous.$$"
    rm -rf "$old"
    mv "$app" "$old" || fail "Couldn't move the installed Kage aside."
    restore() {
      rm -rf "$app"
      mv "$old" "$app"
      [ "$relaunch" = 1 ] && open "$app"
    }
    if ! ditto "$new" "$app"; then
      restore
      fail "Couldn't install the new Kage; the previous one was put back."
    fi
    if [ "$relaunch" = 1 ]; then
      open "$app" || { restore; fail "Couldn't start the new Kage; the previous one was put back."; }
      n=0
      while [ -z "$(running)" ]; do
        n=$((n + 1))
        if [ "$n" -gt 30 ]; then
          restore
          fail "The new Kage didn't start; the previous one was put back."
        fi
        sleep 1
      done
    fi
    rm -rf "$old"
    printf 'KAGE_UPDATE_OK\t%s\n' "$version"

    """#

  static func arguments(
    version: String,
    zipURL: String,
    checksumsURL: String,
    installPath: String = installPath,
    relaunch: Bool = true
  ) -> [String] {
    ["/bin/sh", "-c", script, scriptName, version, zipURL, checksumsURL, installPath, relaunch ? "1" : "0"]
  }

  struct Invocation: Equatable, Sendable {
    var executableURL: URL
    var arguments: [String]
  }

  static func invocation(host: RemoteKageHost, version: String) -> Result<Invocation, RemoteKageUpdateError> {
    guard RemoteKageCommand.isSafe(host) else {
      return .failure(RemoteKageUpdateError(message: "\(host.name)’s address or username isn’t valid."))
    }
    let script = arguments(
      version: version,
      zipURL: releaseAssetURL(version: version, asset: "Kage.app.zip"),
      checksumsURL: releaseAssetURL(version: version, asset: "checksums.json")
    )
    let ssh = SSHCommand.invocation(
      host: host.remoteHost,
      executable: script[0],
      arguments: Array(script.dropFirst()),
      workingDirectory: nil,
      extraOptions: SSHCommand.backgroundProbeOptions + ["-T"]
    )
    return .success(Invocation(executableURL: ssh.executableURL, arguments: ssh.arguments))
  }

  /// The installed version, or why the update didn't happen.
  static func outcome(fromOutput output: String, status: Int32) -> Result<String, RemoteKageUpdateError> {
    for line in output.split(whereSeparator: \.isNewline).reversed() {
      let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
      guard fields.count == 2 else { continue }
      if fields[0] == "KAGE_UPDATE_OK" { return .success(fields[1]) }
      if fields[0] == "KAGE_UPDATE_ERROR" { return .failure(RemoteKageUpdateError(message: fields[1])) }
    }
    if status == 255 { return .failure(RemoteKageUpdateError(message: "Couldn't reach the host.")) }
    return .failure(RemoteKageUpdateError(message: "The update stopped without saying why (exit \(status))."))
  }
}
