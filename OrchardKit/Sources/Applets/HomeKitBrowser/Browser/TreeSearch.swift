import Foundation

/// One item of the tree whose name matches a search, with the names of its
/// parents.
struct TreeSearchResult: Equatable, Identifiable, Sendable {
  /// The id of the tree item, so that selecting the result selects the item.
  let id: TreeItem.ID
  let kind: TreeItemKind
  /// The display name.
  let name: String
  /// The names of the item's parents, from the home down, joined with " › ".
  /// Empty for the home.
  let path: String

  var symbol: String { kind.symbol }
}

/// The search of a home's tree by name.
enum TreeSearch {
  /// Whether `query` searches: it has more than spaces.
  static func isSearching(_ query: String) -> Bool {
    !trimmed(query).isEmpty
  }

  /// Each item from `home` down, the home included, whose display name
  /// contains the trimmed `query` in any case, in tree order. A query of only
  /// spaces finds nothing.
  static func results(in home: TreeItem, matching query: String) -> [TreeSearchResult] {
    let query = trimmed(query)
    guard !query.isEmpty else { return [] }
    var results: [TreeSearchResult] = []
    walk(home, parents: []) { item, parents in
      if item.name.localizedCaseInsensitiveContains(query) {
        results.append(
          TreeSearchResult(
            id: item.id,
            kind: item.kind,
            name: item.name,
            path: parents.joined(separator: " › ")
          )
        )
      }
    }
    return results
  }

  private static func trimmed(_ query: String) -> String {
    query.trimmingCharacters(in: .whitespaces)
  }

  /// Visits `item`, then each item under it, depth first.
  private static func walk(
    _ item: TreeItem,
    parents: [String],
    visit: (TreeItem, [String]) -> Void
  ) {
    visit(item, parents)
    for child in item.children ?? [] {
      walk(child, parents: parents + [item.name], visit: visit)
    }
  }
}
