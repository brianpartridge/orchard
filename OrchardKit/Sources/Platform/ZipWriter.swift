import Foundation

/// Writes a folder and everything below it into one zip, without compression.
///
/// Each item is stored as it is: a file with its bytes, a folder as an empty
/// entry whose name ends in `/`, and a symbolic link as its target, never
/// followed. Each entry keeps the item's POSIX permissions and modification
/// date. Names are UTF-8 and start with the folder's own name.
///
/// It needs no system service, so it works the same in tests, in CI and on a
/// device. It has no Zip64, so a zip holds at most 65,535 entries and 4 GB.
struct ZipWriter {
  /// The time zone of the dates in the zip. The format stores local time.
  var timeZone: TimeZone

  /// Zips `folder` into a new file at `destination`. Throws, and writes
  /// nothing, when `destination` already exists.
  ///
  /// The zip is written to a hidden sibling, `.<name>.partial`, and moved to
  /// `destination` only once it is complete. So a failure never leaves a
  /// broken zip at `destination`; nothing deletes the partial file.
  func zip(_ folder: URL, to destination: URL) throws {
    guard !FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) else {
      throw CocoaError(.fileWriteFileExists, userInfo: [NSURLErrorKey: destination])
    }
    let partial = destination.deletingLastPathComponent()
      .appending(component: ".\(destination.lastPathComponent).partial")
    try write(folder, to: partial)
    try FileManager.default.moveItem(at: partial, to: destination)
  }

  private func write(_ folder: URL, to destination: URL) throws {
    let base = folder.deletingLastPathComponent()
    let root = folder.lastPathComponent
    var paths = [root]
    let folderPath = folder.path(percentEncoded: false)
    guard let enumerator = FileManager.default.enumerator(atPath: folderPath) else {
      throw ZipWriterError.unreadable(root)
    }
    for case let path as String in enumerator {
      paths.append("\(root)/\(path)")
    }
    paths.sort()

    try Data().write(to: destination, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: destination)
    var closesAtTheEnd = false
    // Only on the way out with an error, which matters more than this one.
    defer { if !closesAtTheEnd { try? output.close() } }

    var centralDirectory = Data()
    var entryCount = 0
    for path in paths {
      let url = base.appending(path: path, directoryHint: .notDirectory)
      let item = try Item(at: url, path: path)
      let offset = try output.offset()
      guard entryCount < Int(UInt16.max), offset < UInt64(UInt32.max) else {
        throw ZipWriterError.tooLarge
      }
      let name = item.isFolder ? "\(path)/" : path
      let entry = try writeEntry(item, named: Data(name.utf8), to: output)
      centralDirectory.append(
        centralDirectoryHeader(for: item, named: Data(name.utf8), entry: entry, at: UInt32(offset))
      )
      entryCount += 1
    }

    let directoryOffset = try output.offset()
    guard directoryOffset + UInt64(centralDirectory.count) < UInt64(UInt32.max) else {
      throw ZipWriterError.tooLarge
    }
    var end = Data()
    end.appendLittleEndian(UInt32(0x0605_4b50))
    end.appendLittleEndian(UInt16(0))  // This disk.
    end.appendLittleEndian(UInt16(0))  // The disk with the central directory.
    end.appendLittleEndian(UInt16(entryCount))
    end.appendLittleEndian(UInt16(entryCount))
    end.appendLittleEndian(UInt32(centralDirectory.count))
    end.appendLittleEndian(UInt32(directoryOffset))
    end.appendLittleEndian(UInt16(0))  // No comment.
    try output.write(contentsOf: centralDirectory)
    try output.write(contentsOf: end)
    closesAtTheEnd = true
    try output.close()
  }

  /// Writes the local header and the data of `item`. The header is written
  /// first with no checksum, and filled in once the data has been read.
  private func writeEntry(_ item: Item, named name: Data, to output: FileHandle) throws -> Entry {
    let headerOffset = try output.offset()
    let modified = dosDateTime(item.modified)
    var header = Data()
    header.appendLittleEndian(UInt32(0x0403_4b50))
    header.appendLittleEndian(Self.versionNeeded)
    header.appendLittleEndian(Self.utf8Names)
    header.appendLittleEndian(UInt16(0))  // Stored.
    header.appendLittleEndian(modified.time)
    header.appendLittleEndian(modified.date)
    header.appendLittleEndian(UInt32(0))  // CRC-32, filled in below.
    header.appendLittleEndian(UInt32(0))  // Compressed size, filled in below.
    header.appendLittleEndian(UInt32(0))  // Size, filled in below.
    header.appendLittleEndian(UInt16(name.count))
    header.appendLittleEndian(UInt16(0))  // No extra field.
    header.append(name)
    try output.write(contentsOf: header)

    var checksum = CRC32()
    var size: UInt64 = 0
    switch item.kind {
    case .folder:
      break
    case .link(let target):
      checksum.update(target)
      size = UInt64(target.count)
      try output.write(contentsOf: target)
    case .file:
      let input = try FileHandle(forReadingFrom: item.url)
      defer { try? input.close() }
      while let chunk = try input.read(upToCount: Self.chunkSize), !chunk.isEmpty {
        checksum.update(chunk)
        size += UInt64(chunk.count)
        guard size < UInt64(UInt32.max) else { throw ZipWriterError.tooLarge }
        try output.write(contentsOf: chunk)
      }
    }

    let entry = Entry(crc: checksum.value, size: UInt32(size), modified: modified)
    let end = try output.offset()
    var sizes = Data()
    sizes.appendLittleEndian(entry.crc)
    sizes.appendLittleEndian(entry.size)
    sizes.appendLittleEndian(entry.size)
    try output.seek(toOffset: headerOffset + 14)
    try output.write(contentsOf: sizes)
    try output.seek(toOffset: end)
    return entry
  }

  private func centralDirectoryHeader(
    for item: Item,
    named name: Data,
    entry: Entry,
    at offset: UInt32
  ) -> Data {
    var header = Data()
    header.appendLittleEndian(UInt32(0x0201_4b50))
    header.appendLittleEndian(Self.versionMadeByUnix)
    header.appendLittleEndian(Self.versionNeeded)
    header.appendLittleEndian(Self.utf8Names)
    header.appendLittleEndian(UInt16(0))  // Stored.
    header.appendLittleEndian(entry.modified.time)
    header.appendLittleEndian(entry.modified.date)
    header.appendLittleEndian(entry.crc)
    header.appendLittleEndian(entry.size)
    header.appendLittleEndian(entry.size)
    header.appendLittleEndian(UInt16(name.count))
    header.appendLittleEndian(UInt16(0))  // No extra field.
    header.appendLittleEndian(UInt16(0))  // No comment.
    header.appendLittleEndian(UInt16(0))  // The disk where the entry starts.
    header.appendLittleEndian(UInt16(0))  // Internal attributes.
    // The high half has the Unix mode; bit 4 of the low half marks a folder for MS-DOS.
    header.appendLittleEndian(UInt32(item.mode) << 16 | (item.isFolder ? 0x10 : 0))
    header.appendLittleEndian(offset)
    header.append(name)
    return header
  }

  /// Version 2.0, the first that has folders. The high byte says Unix, so
  /// readers take the mode from the external attributes.
  private static let versionMadeByUnix: UInt16 = 3 << 8 | 20
  private static let versionNeeded: UInt16 = 20
  /// General purpose flag bit 11: the names are UTF-8.
  private static let utf8Names: UInt16 = 1 << 11
  private static let chunkSize = 1 << 20

  /// One item below the folder, read without following a symbolic link.
  private struct Item {
    let url: URL
    let kind: Kind
    /// The Unix file type and permission bits.
    let mode: UInt16
    let modified: Date

    enum Kind {
      case file
      case folder
      /// The target of the link, as it is written in the link.
      case link(Data)
    }

    var isFolder: Bool {
      if case .folder = kind { true } else { false }
    }

    init(at url: URL, path: String) throws {
      let filePath = url.path(percentEncoded: false)
      let attributes = try FileManager.default.attributesOfItem(atPath: filePath)
      let permissions = UInt16(truncatingIfNeeded: (attributes[.posixPermissions] as? Int) ?? 0o644) & 0o7777
      switch attributes[.type] as? FileAttributeType {
      case .typeRegular:
        kind = .file
        mode = UInt16(S_IFREG) | permissions
      case .typeDirectory:
        kind = .folder
        mode = UInt16(S_IFDIR) | permissions
      case .typeSymbolicLink:
        let target = try FileManager.default.destinationOfSymbolicLink(atPath: filePath)
        kind = .link(Data(target.utf8))
        mode = UInt16(S_IFLNK) | permissions
      default:
        throw ZipWriterError.unsupportedItem(path)
      }
      self.url = url
      self.modified = (attributes[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
    }
  }

  private struct Entry {
    let crc: UInt32
    let size: UInt32
    let modified: DOSDateTime
  }
}

enum ZipWriterError: Error, Equatable {
  /// The folder could not be listed.
  case unreadable(String)
  /// The item is neither a file, a folder nor a symbolic link.
  case unsupportedItem(String)
  /// The zip would pass 65,535 entries or 4 GB, which needs Zip64.
  case tooLarge
}

extension ZipWriter {
  /// A date and time in MS-DOS format, as zip stores them.
  struct DOSDateTime: Equatable {
    let date: UInt16
    let time: UInt16
  }

  /// `date` in MS-DOS format in ``timeZone``. A date before 1980, which the
  /// format cannot hold, becomes the first moment of 1980.
  func dosDateTime(_ date: Date) -> DOSDateTime {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    guard let year = parts.year, year >= 1980 else {
      return DOSDateTime(date: 1 << 5 | 1, time: 0)
    }
    let clampedYear = min(year, 2107)
    let day = UInt16(clampedYear - 1980) << 9 | UInt16(parts.month ?? 1) << 5 | UInt16(parts.day ?? 1)
    let time =
      UInt16(parts.hour ?? 0) << 11 | UInt16(parts.minute ?? 0) << 5 | UInt16((parts.second ?? 0) / 2)
    return DOSDateTime(date: day, time: time)
  }
}

/// The CRC-32 of the zip format: polynomial 0xEDB88320, reflected.
struct CRC32 {
  var value: UInt32 { ~state }
  private var state: UInt32 = 0xFFFF_FFFF

  mutating func update(_ data: Data) {
    var crc = state
    for byte in data {
      crc = Self.table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
    }
    state = crc
  }

  private static let table: [UInt32] = (0..<256).map { index in
    var crc = UInt32(index)
    for _ in 0..<8 {
      crc = crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1
    }
    return crc
  }
}

extension Data {
  fileprivate mutating func appendLittleEndian(_ value: UInt16) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }

  fileprivate mutating func appendLittleEndian(_ value: UInt32) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
}
