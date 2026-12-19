import Dependencies
import Foundation

/// The version, the build number and the commit of this build of Orchard.
struct AppInfo: Equatable, Sendable {
  /// `CFBundleShortVersionString`, such as `0.1`.
  var version: String
  /// `CFBundleVersion`: Xcode Cloud's build number, or `1` for a local build.
  var build: String
  /// `OrchardGitSHA`: the full commit, or `local` for a build not made by
  /// Xcode Cloud.
  var gitSHA: String

  /// The first seven characters of a commit, as git shows it. Any other value,
  /// such as `local`, stays as it is.
  var shortSHA: String {
    let isCommit = gitSHA.count > 7 && gitSHA.allSatisfy(\.isHexDigit)
    return isCommit ? String(gitSHA.prefix(7)) : gitSHA
  }

  /// One line for a bug report. It is not translated, so every report reads
  /// the same.
  var summary: String {
    "Orchard \(version) (\(build)), commit \(shortSHA)"
  }
}

extension AppInfo: DependencyKey {
  /// The values in the app's Info.plist. Xcode writes the version and the
  /// build there; `App/Config/Shared.xcconfig` writes the commit. A key
  /// missing from Info.plist shows as `unknown`.
  static var liveValue: AppInfo {
    let plist = Bundle.main.infoDictionary ?? [:]
    func value(_ key: String) -> String {
      plist[key] as? String ?? "unknown"
    }
    return AppInfo(
      version: value("CFBundleShortVersionString"),
      build: value("CFBundleVersion"),
      gitSHA: value("OrchardGitSHA")
    )
  }

  /// A test that reads the values without setting them fails.
  static var testValue: AppInfo {
    reportIssue("A test read AppInfo without setting it.")
    return AppInfo(version: "", build: "", gitSHA: "")
  }
}

extension DependencyValues {
  /// The version, the build number and the commit of this build.
  var appInfo: AppInfo {
    get { self[AppInfo.self] }
    set { self[AppInfo.self] = newValue }
  }
}
