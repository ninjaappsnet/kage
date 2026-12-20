// KAGE PATCH (see KAGE-PATCHES.md): content whose links are plain text.

extension MarkdownContent {
  /// The content with every link replaced by the text or picture it showed.
  public func withoutLinks() -> MarkdownContent {
    MarkdownContent(
      blocks: self.blocks.rewrite { (inline: InlineNode) -> [InlineNode] in
        guard case .link(_, let children) = inline else { return [inline] }
        return children
      }
    )
  }
}
