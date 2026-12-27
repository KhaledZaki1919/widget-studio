import Compression
import Foundation

/// The design file inside the picture itself (ADR-050): a private PNG chunk (`wsDg`) that viewers skip. The picture
/// alone then brings back everything, photos included, as long as it is sent as it is. An app that makes a new
/// picture of it (a chat's photo compression, a screenshot) drops the chunk; the QR codes drawn on it remain.
public enum DesignPicture {
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    /// Lowercase letters mark it optional, private and safe to copy.
    static let type = Array("wsDg".utf8)
    /// A design file with a photo is far smaller; a chunk that claims more is refused before it fills the memory.
    static let maxFile = 24_000_000

    /// The PNG with `file` inside; unchanged when it can't be added.
    public static func embed(_ file: Data, in png: Data) -> Data {
        let bytes = [UInt8](png)
        guard (1...maxFile).contains(file.count), let end = chunks(of: bytes).last(where: { $0.type == Array("IEND".utf8) }),
              let compressed = try? (file as NSData).compressed(using: .zlib) as Data else { return png }
        let body = type + bigEndian(file.count) + [UInt8](compressed)
        let chunk = bigEndian(body.count - 4) + body + bigEndian(Int(crc(body)))
        var result = Data(bytes[..<end.start])
        result.append(contentsOf: chunk)
        result.append(contentsOf: bytes[end.start...])
        return result
    }

    /// The design file a picture carries, if it is whole.
    public static func file(in picture: Data) -> Data? {
        guard picture.count <= 60_000_000, picture.starts(with: signature) else { return nil }
        let bytes = [UInt8](picture)
        guard let chunk = chunks(of: bytes).first(where: { $0.type == type }), chunk.data.count > 4 else { return nil }
        let end = chunk.data.upperBound
        guard Int(crc(bytes[(chunk.data.lowerBound - 4)..<end])) == number(bytes, at: end) else { return nil }
        let size = number(bytes, at: chunk.data.lowerBound)
        guard (1...maxFile).contains(size) else { return nil }
        let source = Array(bytes[(chunk.data.lowerBound + 4)..<end])
        // One byte more than promised shows a chunk that expands further.
        var output = [UInt8](repeating: 0, count: size + 1)
        let count = source.withUnsafeBufferPointer { from in
            output.withUnsafeMutableBufferPointer { into -> Int in
                guard let start = from.baseAddress, let target = into.baseAddress else { return 0 }
                return compression_decode_buffer(target, into.count, start, from.count, nil, COMPRESSION_ZLIB)
            }
        }
        return count == size ? Data(output[..<size]) : nil
    }

    private struct Chunk {
        let start: Int
        let type: [UInt8]
        let data: Range<Int>
    }

    private static func chunks(of bytes: [UInt8]) -> [Chunk] {
        guard bytes.starts(with: signature) else { return [] }
        var found: [Chunk] = []
        var position = signature.count
        while position + 12 <= bytes.count {
            let data = (position + 8)..<(position + 8 + number(bytes, at: position))
            guard data.upperBound + 4 <= bytes.count else { break }
            found.append(Chunk(start: position, type: Array(bytes[(position + 4)..<(position + 8)]), data: data))
            position = data.upperBound + 4
        }
        return found
    }

    private static func number(_ bytes: [UInt8], at index: Int) -> Int {
        bytes[index..<(index + 4)].reduce(0) { $0 << 8 | Int($1) }
    }

    private static func bigEndian(_ value: Int) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    private static func crc(_ bytes: some Sequence<UInt8>) -> UInt32 {
        ~bytes.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }
}
