import Foundation

/// Who reviews a PR after it leaves draft. The key `prReviewer` in `settings.json` picks it.
/// The early review before each push does not depend on it.
public struct PRReviewerSetting: Equatable, Sendable, CustomStringConvertible {
  public enum Reviewer: String, Equatable, Sendable {
    /// The Claude critic, a worker that pear starts.
    case claude
    /// GitHub Copilot. pear asks for its review as pear-robot.
    case copilot
  }

  /// The key in the settings file.
  static let key = "prReviewer"

  public var reviewer: Reviewer
  /// Why the reviewer is `claude` although the file does not say so. Nothing when the file says it.
  public var problem: String?

  public init(_ reviewer: Reviewer = .claude, problem: String? = nil) {
    self.reviewer = reviewer
    self.problem = problem
  }

  /// Reads the file each time, so a change applies from the next tick. A file that does not say
  /// `claude` or `copilot` means `claude`.
  public init(file: URL) {
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      self.init(problem: "\(file.path) does not exist")
      return
    } catch {
      self.init(problem: "pear cannot read \(file.path)")
      return
    }
    guard let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      self.init(problem: "\(file.path) is not a JSON object")
      return
    }
    guard let value = settings[Self.key] else {
      self.init(problem: "\(file.path) has no \(Self.key)")
      return
    }
    guard let name = value as? String, let reviewer = Reviewer(rawValue: name) else {
      self.init(problem: "\(Self.key) is \(Self.text(of: value)), and pear knows only claude and copilot")
      return
    }
    self.init(reviewer)
  }

  /// The line of `pear status`, and of a tick when the file has a problem.
  public var description: String {
    "PR reviewer: \(reviewer.rawValue)" + (problem.map { ", because \($0)" } ?? "")
  }

  /// The value as JSON, so that a number and a string with the same text look different.
  private static func text(of value: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else {
      return "not JSON"
    }
    return String(decoding: data, as: UTF8.self)
  }
}
