import Compression
import CryptoKit
import Foundation

/// Append-only local history. Full blocks are encoded once and reused by value
/// across primary/backup writes. The shared folder still gets individual operations.
struct RepositoryJournalColumn<Row: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    private static var blockSize: Int { 128 }
    private(set) var rows: [Row] = []
    private var blocks: [Block] = []
    var hasBlocks: Bool { !blocks.isEmpty }

    init() {}

    mutating func append(_ row: Row) { rows.append(row) }

    mutating func seal() throws {
        var start = blocks.count * Self.blockSize
        while rows.count - start >= Self.blockSize {
            let end = start + Self.blockSize
            let bytes = try JSONEncoder().encode(Array(rows[start..<end]))
            blocks.append(try Block(bytes))
            start = end
        }
    }

    private enum Keys: String, CodingKey { case blocks, tail, count }

    func encode(to encoder: any Encoder) throws {
        guard hasBlocks else {
            try rows.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(blocks, forKey: .blocks)
        var tail = container.nestedUnkeyedContainer(forKey: .tail)
        for row in rows.dropFirst(blocks.count * Self.blockSize) {
            try tail.encode(row)
        }
        try container.encode(rows.count, forKey: .count)
    }

    init(from decoder: any Decoder) throws {
        if (try? decoder.unkeyedContainer()) != nil {
            rows = try [Row](from: decoder)
            return
        }
        let container = try decoder.container(keyedBy: Keys.self)
        blocks = try container.decode([Block].self, forKey: .blocks)
        let tail = try container.decode([Row].self, forKey: .tail)
        let count = try container.decode(Int.self, forKey: .count)
        guard !blocks.isEmpty, tail.count < Self.blockSize,
              count == blocks.count * Self.blockSize + tail.count else {
            throw RepositoryError.invalidRecord("invalid journal block count")
        }
        rows.reserveCapacity(count)
        let decoder = JSONDecoder()
        for block in blocks {
            let entries = try decoder.decode([Row].self, from: block.decoded())
            guard entries.count == Self.blockSize else {
                throw RepositoryError.invalidRecord("incomplete journal block")
            }
            rows.append(contentsOf: entries)
        }
        rows.append(contentsOf: tail)
    }

    private struct Block: Codable, Equatable, Sendable {
        // Keep unusually large batches verbatim rather than letting an untrusted
        // length request an unbounded decompression buffer on the next open.
        private static var maximumDecodedBytes: Int { 8 * 1024 * 1024 }
        let payload: Data
        let decodedSize: Int
        let checksum: Data

        init(_ bytes: Data) throws {
            checksum = Data(SHA256.hash(data: bytes))
            if bytes.count <= Self.maximumDecodedBytes {
                let compressed = try (bytes as NSData).compressed(using: .lzfse) as Data
                if compressed.count < bytes.count {
                    payload = compressed
                    decodedSize = bytes.count
                    return
                }
            }
            payload = bytes
            decodedSize = 0
        }

        func decoded() throws -> Data {
            guard !payload.isEmpty, (0...Self.maximumDecodedBytes).contains(decodedSize) else {
                throw RepositoryError.invalidRecord("invalid journal block size")
            }
            var bytes: Data
            if decodedSize == 0 {
                bytes = payload
            } else {
                // One extra byte distinguishes a truncated output from an exact fit.
                bytes = Data(count: decodedSize + 1)
                let written = bytes.withUnsafeMutableBytes { output in
                    payload.withUnsafeBytes { input in
                        compression_decode_buffer(
                            output.bindMemory(to: UInt8.self).baseAddress!, output.count,
                            input.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_LZFSE
                        )
                    }
                }
                guard written == decodedSize else {
                    throw RepositoryError.invalidRecord("damaged journal block")
                }
                bytes.removeLast()
            }
            guard Data(SHA256.hash(data: bytes)) == checksum else {
                throw RepositoryError.invalidRecord("journal checksum mismatch")
            }
            return bytes
        }
    }
}
