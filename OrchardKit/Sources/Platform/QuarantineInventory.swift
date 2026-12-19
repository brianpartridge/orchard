import AppletKit
import Foundation

/// The entries in `Application Support/Quarantine/`, with their reasons and sizes.
///
/// It reads each entry's `reason.json` and the sizes that the file system
/// keeps. It opens no other file, and nothing inside a sandbox. It needs no
/// applet, so the entries of an applet that is not in this build are listed too.
///
/// It is SPI, so that no applet can read another applet's quarantined data.
@_spi(AppletHost) public struct QuarantineInventory: Sendable {
  public let roots: StorageRoots

  public init(roots: StorageRoots) {
    self.roots = roots
  }

  /// Every quarantine entry, the newest first, then by applet id.
  ///
  /// A folder whose name is no applet id, a file, and a symbolic link are not
  /// entries that Orchard made, so they are left out. An entry whose
  /// `reason.json` cannot be read is listed with no record, and one that
  /// cannot be read in full is listed with no size.
  ///
  /// - Throws: ``DataInventoryError/linked`` when the `Quarantine` folder is a
  ///   symbolic link, and lists nothing behind it, or the error of listing
  ///   the `Quarantine` folder or the folder of one applet in it.
  public func entries() throws -> [QuarantineEntry] {
    let quarantine = roots.applicationSupport.appending(component: "Quarantine", directoryHint: .isDirectory)
    guard !isSymbolicLink(quarantine) else { throw DataInventoryError.linked }
    let applets: [URL]
    do {
      applets = try FileManager.default.contentsOfDirectory(at: quarantine, includingPropertiesForKeys: nil)
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
    var entries: [QuarantineEntry] = []
    for folder in applets {
      guard let id = AppletID(rawValue: folder.lastPathComponent), isFolder(folder) else { continue }
      // A folder that cannot be listed throws, so that no list leaves its
      // entries out without saying so.
      let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      for item in items where isFolder(item) {
        let url = AppletPaths(id: id, roots: roots).quarantine.appending(
          component: item.lastPathComponent,
          directoryHint: .isDirectory
        )
        entries.append(
          QuarantineEntry(
            applet: id,
            name: item.lastPathComponent,
            url: url,
            record: try? QuarantineRecord(entry: url),
            byteCount: try? byteCount(below: url)
          )
        )
      }
    }
    // Names start with the time of the move, so they sort by time.
    return entries.sorted { first, second in
      first.name == second.name ? first.applet.rawValue < second.applet.rawValue : first.name > second.name
    }
  }

  /// Whether `url` is a folder itself, not a symbolic link to one.
  private func isFolder(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    return values?.isSymbolicLink != true && values?.isDirectory == true
  }
}

/// One move aside: the folder `Quarantine/<applet>/<name>/`.
public struct QuarantineEntry: Equatable, Identifiable, Sendable {
  public var applet: AppletID
  /// The folder's name: the time of the move, with a short id when two moves met.
  public var name: String
  public var url: URL
  /// The entry's `reason.json`, or `nil` when it cannot be read.
  public var record: QuarantineRecord?
  /// The sum of the sizes of the entry's files, in bytes, or `nil` when an
  /// item in it could not be read.
  public var byteCount: Int64?

  public init(applet: AppletID, name: String, url: URL, record: QuarantineRecord?, byteCount: Int64?) {
    self.applet = applet
    self.name = name
    self.url = url
    self.record = record
    self.byteCount = byteCount
  }

  /// `<applet>/<name>`, unique among the entries.
  public var id: String { "\(applet.rawValue)/\(name)" }

  /// When the data moved: from `reason.json`, or from the folder's name when
  /// that cannot be read.
  public var movedAt: Date? {
    // A name is the timestamp, then `-` and a short id when two moves met.
    record?.movedAt ?? (try? Date(String(name.prefix { $0 != "-" }), strategy: Quarantine.timestampStyle))
  }
}
