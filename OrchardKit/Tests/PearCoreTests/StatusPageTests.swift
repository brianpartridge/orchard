import Foundation
import Testing

@testable import PearCore

@Suite struct StatusPageTests {
  private let home: TemporaryFolder
  private let folder: PearFolder

  init() throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
  }

  /// - Parameter reply: What GitHub sends. Nothing means that `gh` fails.
  private func page(_ reply: String?) -> StatusPage {
    let runner = CommandRunner { command in
      #expect(
        [command.executable] + command.arguments == [
          "gh", "api", "-H", "Accept: application/vnd.github.raw+json",
          "repos/brianpartridge/orchard/contents/Tools/pear/www/index.html?ref=main",
        ]
      )
      #expect(command.environment == ["GH_TOKEN": "token"])
      guard let reply else { return CommandResult(exitCode: 1, errorOutput: Data("no".utf8)) }
      return CommandResult(output: Data(reply.utf8))
    }
    return StatusPage(
      folder: folder,
      github: GitHubWriter(config: PearConfig(), runner: runner, token: "token")
    )
  }

  private var installed: URL {
    folder.statusFile.deletingLastPathComponent().appending(path: "index.html")
  }

  private func saveInstalled(_ text: String) throws {
    try FileManager.default.createDirectory(
      at: installed.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data(text.utf8).write(to: installed)
  }

  @Test func installsThePageBesideTheStatusFile() async throws {
    try await page("<p>One</p>\n").install()

    #expect(try String(contentsOf: installed, encoding: .utf8) == "<p>One</p>\n")
  }

  @Test func replacesAChangedPage() async throws {
    try saveInstalled("<p>One</p>\n")

    try await page("<p>Two</p>\n").install()

    #expect(try String(contentsOf: installed, encoding: .utf8) == "<p>Two</p>\n")
  }

  @Test func leavesTheSamePageAsItIs() async throws {
    try saveInstalled("<p>One</p>\n")
    let before = try FileManager.default.attributesOfItem(atPath: installed.path)[.systemFileNumber]

    try await page("<p>One</p>\n").install()

    let after = try FileManager.default.attributesOfItem(atPath: installed.path)[.systemFileNumber]
    #expect(after as? Int == before as? Int)
  }

  @Test func keepsTheOldPageWhenGitHubFails() async throws {
    try saveInstalled("<p>Old</p>\n")

    await #expect(throws: GitHubError.self) { try await page(nil).install() }

    #expect(try String(contentsOf: installed, encoding: .utf8) == "<p>Old</p>\n")
  }

  @Test func keepsTheOldPageWhenGitHubSendsNothing() async throws {
    try saveInstalled("<p>Old</p>\n")

    await #expect(throws: StatusPage.Problem.self) { try await page("").install() }

    #expect(try String(contentsOf: installed, encoding: .utf8) == "<p>Old</p>\n")
  }

  /// The page puts text from GitHub on the screen only as text. These are the ways that a
  /// script can turn a string into HTML or code.
  @Test func thePageUsesNoInnerHTML() throws {
    let page = URL(filePath: #filePath)
      .deletingLastPathComponent()
      .appending(path: "../../../\(StatusPage.pathInRepo)")
      .standardized
    let text = try String(contentsOf: page, encoding: .utf8)

    let words = [
      "innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "createContextualFragment",
      "DOMParser", "srcdoc", "eval(", "Function(", "setTimeout(\"", "setInterval(\"", "javascript:",
    ]
    #expect(words.filter { text.contains($0) } == [])
    // The browser refuses each of these ways too, also one that this list does not name.
    #expect(text.contains("require-trusted-types-for 'script'"))
  }
}
