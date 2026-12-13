import Foundation

/// The log of one run. It gets each line when the line is complete.
///
/// A worker can print its environment, and pear shows the end of a log on GitHub. So
/// the token never gets into this file.
struct WorkerLog {
  private let file: FileHandle
  private let secret: Data
  private var line = Data()

  init(file: FileHandle, secret: String) {
    self.file = file
    self.secret = Data(secret.utf8)
  }

  mutating func append(_ data: Data) throws {
    line.append(data)
    guard let end = line.lastIndex(of: UInt8(ascii: "\n")) else { return }
    try write(line[...end])
    line = Data(line[(end + 1)...])
  }

  /// Writes a last line that has no end.
  mutating func finish() throws {
    guard !line.isEmpty else { return }
    try append(Data("\n".utf8))
  }

  private func write(_ data: Data) throws {
    var data = Data(data)
    while !secret.isEmpty, let range = data.range(of: secret) {
      data.replaceSubrange(range, with: Data("[token]".utf8))
    }
    try file.write(contentsOf: data)
  }
}
