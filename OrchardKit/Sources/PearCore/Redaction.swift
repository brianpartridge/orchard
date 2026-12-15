import Foundation

/// Takes private parts out of text that leaves pear: a comment on GitHub, or the status page,
/// which anyone on the home network can read.
enum Redaction {
  static func clean(_ text: String, home: URL) -> String {
    text
      .replacing(home.path, with: "~")
      .replacing(/[\w.+\-]+@[\w\-]+(\.[\w\-]+)+/, with: "[email]")
      // The supervisor replaces pear-robot's own token. These are the forms of every other one.
      .replacing(/\bgh[pousr]_[A-Za-z0-9]{20,}|\bgithub_pat_[A-Za-z0-9_]{20,}/, with: "[token]")
  }
}
