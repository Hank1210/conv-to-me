import Compression
import Foundation

/// Liest und schreibt ZIP, soweit DOCX und ODT es brauchen: ohne Verschlüsselung und ohne ZIP64.
struct ZipArchive {
    private struct Entry {
        let method: UInt16, checksum: UInt32, packedSize: Int, size: Int, offset: Int
    }

    /// Schützt vor Dateien, die sich beim Entpacken auf viele Gigabyte aufblähen.
    private static let maximumSize = 512 * 1024 * 1024

    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        // Das Verzeichnis steht am Ende, dahinter höchstens ein Kommentar von 64 KB.
        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 0xFFFF), by: -1)
                  .first(where: { bytes[$0...].starts(with: [0x50, 0x4B, 5, 6]) })
        else { throw ConversionError.unreadableSource }
        var position = try number(end + 16, 4)
        for _ in 0..<(try number(end + 10, 2)) {
            guard try number(position, 4) == 0x0201_4B50 else { throw ConversionError.unreadableSource }
            let nameLength = try number(position + 28, 2)
            guard position + 46 + nameLength <= bytes.count else { throw ConversionError.unreadableSource }
            let name = String(decoding: bytes[(position + 46)..<(position + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(method: UInt16(try number(position + 10, 2)),
                                  checksum: UInt32(try number(position + 16, 4)),
                                  packedSize: try number(position + 20, 4), size: try number(position + 24, 4),
                                  offset: try number(position + 42, 4))
            position += 46 + nameLength + (try number(position + 30, 2)) + (try number(position + 32, 2))
        }
    }

    /// `nil`, wenn es die Datei nicht gibt. Wirft, wenn sie beschädigt ist.
    func file(_ name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        let start = entry.offset + 30 + (try number(entry.offset + 26, 2)) + (try number(entry.offset + 28, 2))
        guard try number(entry.offset, 4) == 0x0403_4B50, start + entry.packedSize <= bytes.count,
              entry.size <= Self.maximumSize else { throw ConversionError.unreadableSource }
        let packed = Array(bytes[start..<(start + entry.packedSize)])
        let content: [UInt8]
        switch entry.method {
        case 0: content = packed
        case 8:
            // Ein Byte mehr, damit eine falsche Größenangabe auffällt.
            content = [UInt8](unsafeUninitializedCapacity: entry.size + 1) { buffer, count in
                count = packed.isEmpty ? 0 : compression_decode_buffer(
                    buffer.baseAddress!, buffer.count, packed, packed.count, nil, COMPRESSION_ZLIB)
            }
        default: throw ConversionError.unreadableSource
        }
        guard content.count == entry.size, Self.checksum(content) == entry.checksum
        else { throw ConversionError.unreadableSource }
        return Data(content)
    }

    private func number(_ position: Int, _ length: Int) throws -> Int {
        guard position >= 0, position + length <= bytes.count else { throw ConversionError.unreadableSource }
        return (0..<length).reduce(0) { $0 | Int(bytes[position + $1]) << (8 * $1) }
    }

    // MARK: Schreiben

    static func archive(_ files: [(name: String, content: Data)]) -> Data {
        var result = Data(), directory = Data()
        func append(_ value: Int, _ length: Int, to data: inout Data) {
            for index in 0..<length { data.append(UInt8(truncatingIfNeeded: value >> (8 * index))) }
        }
        for (name, content) in files {
            let bytes = [UInt8](content)
            let packed = [UInt8](unsafeUninitializedCapacity: max(bytes.count, 1)) { buffer, count in
                count = bytes.isEmpty ? 0 : compression_encode_buffer(
                    buffer.baseAddress!, buffer.count, bytes, bytes.count, nil, COMPRESSION_ZLIB)
            }
            // Was sich nicht verkleinern lässt, etwa Bilder, kommt unverändert hinein.
            let isPacked = !packed.isEmpty && packed.count < bytes.count
            let body = isPacked ? packed : bytes
            var fields = Data()
            append(20, 2, to: &fields)
            append(0x0800, 2, to: &fields)
            append(isPacked ? 8 : 0, 2, to: &fields)
            append(0, 2, to: &fields)
            // Festes Datum (1.1.1980): Die Uhrzeit der Umwandlung geht niemanden etwas an.
            append(0x21, 2, to: &fields)
            append(Int(checksum(bytes)), 4, to: &fields)
            append(body.count, 4, to: &fields)
            append(bytes.count, 4, to: &fields)
            append(name.utf8.count, 2, to: &fields)
            append(0, 2, to: &fields)

            append(0x0201_4B50, 4, to: &directory)
            append(20, 2, to: &directory)
            directory += fields
            append(0, 10, to: &directory)
            append(result.count, 4, to: &directory)
            directory += Data(name.utf8)

            append(0x0403_4B50, 4, to: &result)
            result += fields
            result += Data(name.utf8)
            result += Data(body)
        }
        let start = result.count
        result += directory
        append(0x0605_4B50, 4, to: &result)
        append(0, 4, to: &result)
        append(files.count, 2, to: &result)
        append(files.count, 2, to: &result)
        append(directory.count, 4, to: &result)
        append(start, 4, to: &result)
        append(0, 2, to: &result)
        return result
    }

    private static let checksumTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(UInt32.max) { checksumTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }
}
