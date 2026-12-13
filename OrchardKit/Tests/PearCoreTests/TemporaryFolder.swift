import Foundation

/// A folder for one test. It goes away with this value.
final class TemporaryFolder: Sendable {
  let url: URL

  init() throws {
    // The path of the temporary folder has a link in it, and pear refuses links.
    guard let root = realpath(FileManager.default.temporaryDirectory.path, nil) else {
      throw POSIXError(.ENOENT)
    }
    defer { free(root) }
    url = URL(filePath: String(cString: root)).appending(path: "pear-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit { try? FileManager.default.removeItem(at: url) }

  /// Writes a shell script that a test can run. Its folder is in `$here`.
  func script(_ name: String, _ text: String) throws -> String {
    let file = url.appending(path: name)
    try Data("#!/bin/sh\nhere=\"$(dirname \"$0\")\"\n\(text)\n".utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    return file.path
  }

  /// Makes a named pipe. A script that reads it waits until `release` writes to it.
  func gate() throws {
    guard mkfifo(url.appending(path: "gate").path, 0o600) == 0 else { throw POSIXError(.EIO) }
  }

  /// Waits until the script reads the gate, runs `body`, then lets the script go on.
  func release(after body: () throws -> Void = {}) throws {
    let gate = open(url.appending(path: "gate").path, O_WRONLY | O_CLOEXEC)
    guard gate >= 0 else { throw POSIXError(.EIO) }
    defer { close(gate) }
    try body()
    _ = write(gate, "\n", 1)
  }
}
