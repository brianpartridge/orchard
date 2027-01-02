import SwiftUI
import UniformTypeIdentifiers

/// The encoded bytes of a snapshot, for the system's save sheet. The reducer
/// makes the bytes; the view only presents them.
struct SnapshotDocument: FileDocument, Equatable {
  static let readableContentTypes: [UTType] = [.json]

  let data: Data

  init(data: Data) {
    self.data = data
  }

  /// SwiftUI needs a way to read a document. The applet opens snapshots with
  /// `fileImporter` and `SnapshotFilesClient`, so only the save sheet uses this type.
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else {
      throw CocoaError(.fileReadCorruptFile)
    }
    self.data = data
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

/// A snapshot that waits for the user to pick where it goes.
struct SnapshotExport: Equatable {
  /// `HomeKitSnapshot-<name>-<yyyy-MM-dd-HHmm>.json`, the name that the save
  /// sheet suggests.
  var fileName: String
  var document: SnapshotDocument
}
