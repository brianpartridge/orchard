import Foundation

/// Reads the files of a zip: their paths and their contents.
///
/// Enough of the format for the zips that `NSFileCoordinator` makes: it reads
/// the central directory, then each file as stored or deflated. Folders have
/// no entry in the result.
func zipEntries(at url: URL) throws -> [String: Data] {
  let zip = try Data(contentsOf: url)
  let end = try endOfCentralDirectory(in: zip)
  let count = Int(zip.uint16(at: end + 10))
  var offset = Int(zip.uint32(at: end + 16))
  var entries: [String: Data] = [:]
  for _ in 0..<count {
    guard zip.uint32(at: offset) == 0x0201_4b50 else { throw ZipError.badCentralDirectory }
    let method = zip.uint16(at: offset + 10)
    let compressedSize = Int(zip.uint32(at: offset + 20))
    let size = Int(zip.uint32(at: offset + 24))
    let nameLength = Int(zip.uint16(at: offset + 28))
    let extraLength = Int(zip.uint16(at: offset + 30))
    let commentLength = Int(zip.uint16(at: offset + 32))
    let localHeader = Int(zip.uint32(at: offset + 42))
    let nameStart = zip.startIndex + offset + 46
    guard let name = String(data: zip[nameStart..<nameStart + nameLength], encoding: .utf8) else {
      throw ZipError.badName
    }
    offset += 46 + nameLength + extraLength + commentLength

    guard !name.hasSuffix("/") else { continue }
    guard zip.uint32(at: localHeader) == 0x0403_4b50 else { throw ZipError.badLocalHeader }
    let dataStart =
      localHeader + 30 + Int(zip.uint16(at: localHeader + 26)) + Int(zip.uint16(at: localHeader + 28))
    let stored = zip.subdata(in: zip.startIndex + dataStart..<zip.startIndex + dataStart + compressedSize)
    let contents: Data
    switch method {
    case 0:
      contents = stored
    case 8:
      // Raw DEFLATE, which is what Foundation's `.zlib` reads.
      contents = size == 0 ? Data() : try (stored as NSData).decompressed(using: .zlib) as Data
    default:
      throw ZipError.unknownMethod(method)
    }
    entries[name] = contents
  }
  return entries
}

enum ZipError: Error {
  case noEndOfCentralDirectory
  case badCentralDirectory
  case badLocalHeader
  case badName
  case unknownMethod(UInt16)
}

private func endOfCentralDirectory(in zip: Data) throws -> Int {
  var offset = zip.count - 22
  while offset >= 0 {
    if zip.uint32(at: offset) == 0x0605_4b50 { return offset }
    offset -= 1
  }
  throw ZipError.noEndOfCentralDirectory
}

extension Data {
  fileprivate func uint16(at offset: Int) -> UInt16 {
    let start = startIndex + offset
    return UInt16(self[start]) | UInt16(self[start + 1]) << 8
  }

  fileprivate func uint32(at offset: Int) -> UInt32 {
    UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16
  }
}
