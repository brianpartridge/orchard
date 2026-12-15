import Foundation

/// Puts the status page of `main` beside `www/status.json`.
///
/// The page comes from GitHub, not from the clone: a worker can change the refs of the clone, and
/// Brian's working tree can be on any branch.
struct StatusPage {
  /// Where the page is in the repo.
  static let pathInRepo = "Tools/pear/www/index.html"

  struct Problem: Error, CustomStringConvertible {
    var description: String
  }

  var folder: PearFolder
  var github: GitHubWriter

  var file: URL { folder.www.appending(path: "index.html") }

  /// Writes the page only when it changed. It goes to a temporary name first, then replaces the
  /// old one, so the server never sends half a page. When GitHub fails, the old page stays.
  func install() async throws {
    let page = try await github.file(Self.pathInRepo)
    guard !page.isEmpty else { throw Problem(description: "GitHub sent an empty page.") }
    guard (try? Data(contentsOf: file)) != page else { return }
    try FileManager.default.createDirectory(at: folder.www, withIntermediateDirectories: true)
    try page.write(to: file, options: .atomic)
  }
}
