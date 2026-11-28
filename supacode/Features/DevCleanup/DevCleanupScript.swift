import Foundation

/// What a cleanup offers, grouped as the review shows it.
nonisolated enum DevCleanupCategory: String, CaseIterable, Codable, Hashable, Sendable {
  /// Git-ignored build output (`node_modules`, `.build`, `target`, …) inside
  /// worktrees whose branch was merged.
  case mergedWorktreeBuildOutput = "build"
  /// Xcode DerivedData whose project is gone or sits in a merged worktree.
  case xcodeDerivedData = "xcode"
  /// Package manager and tool caches, rebuilt by downloading again.
  case packageCaches = "cache"

  var title: String {
    switch self {
    case .mergedWorktreeBuildOutput: "Build output in merged worktrees"
    case .xcodeDerivedData: "Xcode build data for merged or deleted projects"
    case .packageCaches: "Package and tool caches"
    }
  }

  var explanation: String {
    switch self {
    case .mergedWorktreeBuildOutput: "Ignored by git and rebuilt by your build tools when needed."
    case .xcodeDerivedData: "Xcode rebuilds it the next time the project is opened."
    case .packageCaches: "Downloaded again the next time a build needs them."
    }
  }

  /// Whether the review starts with this group ticked.
  var isSelectedByDefault: Bool { self != .packageCaches }
}

/// The one scanner and deleter, a POSIX `/bin/sh` script so the same code
/// runs on this Mac and, over ssh, on a remote Kage host (which needs nothing
/// from Kage for it). Its input on stdin: `R<TAB>root` for each repository
/// root, `M<TAB>path` for each worktree whose pull request merged, and for
/// `delete`, `X<TAB>path` for each path to delete. `delete` scans again and
/// deletes only the paths that scan still offers, so a stale or forged list can
/// never reach anything else. Network volumes are skipped (`df -l`).
nonisolated enum DevCleanupScript {
  struct Candidate: Equatable, Hashable, Sendable {
    var category: DevCleanupCategory
    var kilobytes: Int64
    var path: String
    /// The worktree's branch for build output, the Xcode project's path for DerivedData.
    var detail: String
  }

  struct DeleteResult: Equatable, Sendable {
    var deleted: [String] = []
    var skipped: [String] = []
    var failed: [String] = []
  }

  static let scriptName = "kage-cleanup"

  /// Caches smaller than this aren't worth offering.
  static let defaultCacheMinimumKB = 100 * 1024

  static let script = #"""
    set -u
    mode=${1:-scan}
    cache_min_kb=${2:-102400}
    tab=$(printf '\t')
    nl='
    '
    roots=''
    prmerged=''
    wanted=''
    while IFS="$tab" read -r kind value; do
      case "$kind" in
        R) roots="$roots$value$nl" ;;
        M) prmerged="$prmerged$value$nl" ;;
        X) wanted="$wanted$value$nl" ;;
      esac
    done

    in_list() { case "$nl$2$nl" in *"$nl$1$nl"*) return 0 ;; esac; return 1; }
    is_local() { df -l "$1" >/dev/null 2>&1; }
    emit() { printf 'ITEM\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }
    size_kb() {
      if [ "$mode" = scan ]; then
        kb=$(du -sk "$1" 2>/dev/null | cut -f1)
        echo "${kb:-0}"
      else
        echo 0
      fi
    }
    default_branch() {
      if ref=$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null); then
        echo "${ref#origin/}"
        return 0
      fi
      for b in main master trunk develop; do
        if git -C "$1" show-ref -q --verify "refs/heads/$b"; then echo "$b"; return 0; fi
      done
      return 1
    }
    # A linked worktree counts as merged when Kage saw its pull request merge, or
    # when its branch is contained in the default branch (here or on origin) and
    # has commits newer than the worktree, so a branch with no work of its own
    # (trivially "contained") never counts.
    is_merged() {
      in_list "$2" "$prmerged" && return 0
      [ -n "$4" ] || return 1
      if ! git -C "$1" merge-base --is-ancestor "refs/heads/$3" "refs/heads/$4" 2>/dev/null; then
        git -C "$1" merge-base --is-ancestor "refs/heads/$3" "refs/remotes/origin/$4" 2>/dev/null || return 1
      fi
      created=$(stat -f %B "$2/.git" 2>/dev/null) || return 1
      tip=$(git -C "$1" log -1 --format=%ct "refs/heads/$3" 2>/dev/null) || return 1
      [ -n "$created" ] && [ -n "$tip" ] && [ "$tip" -gt "$created" ]
    }
    merged_worktrees() {
      printf '%s' "$roots" | while IFS= read -r root; do
        [ -n "$root" ] && [ -d "$root" ] || continue
        is_local "$root" || continue
        def=$(default_branch "$root") || def=''
        { git -C "$root" worktree list --porcelain 2>/dev/null; echo; } | {
          first=1
          wt=''
          br=''
          while IFS= read -r line; do
            case "$line" in
              "worktree "*) wt=${line#worktree }; br='' ;;
              "branch refs/heads/"*) br=${line#branch refs/heads/} ;;
              "")
                if [ -n "$wt" ]; then
                  if [ "$first" = 1 ]; then
                    first=0
                  elif [ -n "$br" ] && [ -d "$wt" ] && is_merged "$root" "$wt" "$br" "$def"; then
                    printf '%s\t%s\n' "$wt" "$br"
                  fi
                fi
                wt=''
                br=''
                ;;
            esac
          done
        }
      done
    }
    scan_artifacts() {
      find "$1" -maxdepth 5 \( -name .git -o -name .hg \) -prune -o -type d \( \
        -name 'node_modules' -o -name '.build' -o -name 'target' -o -name 'dist' -o -name 'build' -o \
        -name '.next' -o -name '.nuxt' -o -name '.turbo' -o -name '.parcel-cache' -o -name '.svelte-kit' -o \
        -name '.gradle' -o -name 'Pods' -o -name 'DerivedData' -o -name '__pycache__' -o -name '.venv' -o \
        -name 'venv' -o -name '.pytest_cache' -o -name '.mypy_cache' -o -name '.dart_tool' -o -name '.expo' -o \
        -name '.angular' -o -name 'coverage' \) -prune -print 2>/dev/null |
        while IFS= read -r p; do
          [ "$p" = "$1" ] && continue
          git -C "$1" check-ignore -q -- "$p/" 2>/dev/null || continue
          emit build "$(size_kb "$p")" "$p" "$2"
        done
    }
    under_any() {
      hit=$(printf '%s' "$2" | while IFS= read -r m; do
        [ -n "$m" ] || continue
        case "$1/" in ("$m/"*) echo hit; break ;; esac
      done)
      [ -n "$hit" ]
    }
    scan_derived_data() {
      dd="$HOME/Library/Developer/Xcode/DerivedData"
      [ -d "$dd" ] || return 0
      for d in "$dd"/*; do
        [ -d "$d" ] && [ ! -L "$d" ] && [ -f "$d/info.plist" ] || continue
        ws=$(/usr/libexec/PlistBuddy -c 'Print :WorkspacePath' "$d/info.plist" 2>/dev/null) || continue
        [ -n "$ws" ] || continue
        case "$ws" in
          /Volumes/*)
            volume=$(printf '%s' "$ws" | cut -d/ -f1-3)
            [ -d "$volume" ] || continue
            ;;
        esac
        if [ -e "$ws" ] && ! under_any "$ws" "$1"; then continue; fi
        emit xcode "$(size_kb "$d")" "$d" "$ws"
      done
    }
    scan_caches() {
      for c in "$HOME/Library/Caches/org.swift.swiftpm" "$HOME/.npm/_cacache" "$HOME/Library/Caches/Yarn" \
        "$HOME/Library/Caches/Homebrew" "$HOME/Library/Caches/go-build" "$HOME/Library/Caches/CocoaPods" \
        "$HOME/.gradle/caches" "$HOME/Library/Developer/CoreSimulator/Caches"; do
        [ -d "$c" ] && [ ! -L "$c" ] || continue
        is_local "$c" || continue
        kb=0
        if [ "$mode" = scan ]; then
          kb=$(du -sk "$c" 2>/dev/null | cut -f1)
          [ "${kb:-0}" -ge "$cache_min_kb" ] || continue
        fi
        emit cache "${kb:-0}" "$c" ''
      done
    }
    all_candidates() {
      merged=$(merged_worktrees)
      merged_paths=$(printf '%s\n' "$merged" | cut -f1)
      printf '%s\n' "$merged" | while IFS="$tab" read -r p b; do
        [ -n "$p" ] || continue
        scan_artifacts "$p" "$b"
      done
      scan_derived_data "$merged_paths"
      scan_caches
    }

    case "$mode" in
      merged)
        merged_worktrees | while IFS="$tab" read -r p b; do
          [ -n "$p" ] && printf 'MERGED\t%s\n' "$p"
        done
        ;;
      scan)
        all_candidates
        ;;
      delete)
        candidates=$(all_candidates | cut -f4)
        printf '%s' "$wanted" | while IFS= read -r p; do
          [ -n "$p" ] || continue
          if in_list "$p" "$candidates"; then
            if rm -rf -- "$p" 2>/dev/null && [ ! -e "$p" ]; then
              printf 'DELETED\t%s\n' "$p"
            else
              printf 'FAILED\t%s\n' "$p"
            fi
          else
            printf 'SKIPPED\t%s\n' "$p"
          fi
        done
        ;;
      *)
        echo "kage-cleanup: unknown mode $mode" >&2
        exit 2
        ;;
    esac
    exit 0
    """#

  static func arguments(mode: String, cacheMinimumKB: Int = defaultCacheMinimumKB) -> [String] {
    ["/bin/sh", "-c", script, scriptName, mode, String(cacheMinimumKB)]
  }

  static func input(repositoryRoots: [String], mergedWorktreePaths: [String], deletePaths: [String] = []) -> String {
    func lines(_ kind: String, _ paths: [String]) -> String {
      paths.compactMap(normalized).map { "\(kind)\t\($0)\n" }.joined()
    }
    return lines("R", repositoryRoots) + lines("M", mergedWorktreePaths) + lines("X", deletePaths)
  }

  /// An absolute path without a trailing slash, or nil for anything the
  /// line-based protocol can't carry.
  static func normalized(_ path: String) -> String? {
    var path = path
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    guard path.hasPrefix("/"), !path.contains("\n"), !path.contains("\t") else { return nil }
    return path
  }

  static func candidates(fromScanOutput output: String) -> [Candidate] {
    output.split(whereSeparator: \.isNewline).compactMap { line in
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard fields.count >= 5, fields[0] == "ITEM",
        let category = DevCleanupCategory(rawValue: fields[1]),
        let kilobytes = Int64(fields[2]),
        fields[3].hasPrefix("/")
      else { return nil }
      return Candidate(
        category: category,
        kilobytes: kilobytes,
        path: fields[3],
        detail: fields[4...].joined(separator: "\t")
      )
    }
  }

  static func mergedWorktrees(fromOutput output: String) -> Set<String> {
    Set(
      output.split(whereSeparator: \.isNewline).compactMap { line in
        let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
        guard fields.count == 2, fields[0] == "MERGED", fields[1].hasPrefix("/") else { return nil }
        return fields[1]
      }
    )
  }

  static func deleteResult(fromOutput output: String) -> DeleteResult {
    var result = DeleteResult()
    for line in output.split(whereSeparator: \.isNewline) {
      let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
      guard fields.count == 2 else { continue }
      switch fields[0] {
      case "DELETED": result.deleted.append(fields[1])
      case "SKIPPED": result.skipped.append(fields[1])
      case "FAILED": result.failed.append(fields[1])
      default: break
      }
    }
    return result
  }
}
