/// The tree guide in front of a row under a project header: a │ for each
/// enclosing level that has more rows below, then ├ or └ for the row itself.
nonisolated struct SidebarTreeGuide: Equatable, Sendable {
  /// One entry per enclosing level, outermost first: true draws a │ there.
  var continuingLevels: [Bool]
  var isLast: Bool
}

nonisolated enum SidebarTreeGuides {
  /// `depths` are the rows' nesting depths in shown order; `continuesAfter`
  /// says more rows of the same project follow at depth 0 (a later group).
  static func guides(depths: [Int], continuesAfter: Bool = false) -> [SidebarTreeGuide] {
    depths.indices.map { index in
      let depth = depths[index]
      return SidebarTreeGuide(
        continuingLevels: (0..<depth).map {
          continues(at: $0, after: index, in: depths, continuesAfter: continuesAfter)
        },
        isLast: !continues(at: depth, after: index, in: depths, continuesAfter: continuesAfter)
      )
    }
  }

  /// Whether a later row sits at `level` before the rows climb above it.
  private static func continues(at level: Int, after index: Int, in depths: [Int], continuesAfter: Bool) -> Bool {
    for depth in depths[(index + 1)...] {
      if depth == level { return true }
      if depth < level { return false }
    }
    return level == 0 && continuesAfter
  }
}
