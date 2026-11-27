import Foundation
import CryptoKit

/// Bencode value (BEP 3).
public indirect enum Bencode: Sendable, Hashable {
    case integer(Int64)
    case bytes(Data)
    case list([Bencode])
    /// Keys are raw byte strings; for torrents they are UTF-8.
    case dictionary([String: Bencode])

    public var string: String? {
        if case .bytes(let d) = self { return String(data: d, encoding: .utf8) }
        return nil
    }
    public var integer: Int64? { if case .integer(let i) = self { return i }; return nil }
    public var list: [Bencode]? { if case .list(let l) = self { return l }; return nil }
    public var dictionary: [String: Bencode]? { if case .dictionary(let d) = self { return d }; return nil }
    public subscript(key: String) -> Bencode? { dictionary?[key] }
}

public enum BencodeError: Error, Sendable, Equatable {
    case unexpectedEnd
    case invalidToken(offset: Int)
    case invalidInteger(offset: Int)
    case trailingData
    case tooDeep
}

/// Decoder that also remembers the byte range of the top-level `info` dictionary,
/// needed to compute the info-hash.
public struct BencodeParser {
    private let bytes: [UInt8]
    private var pos = 0
    private var depth = 0
    public private(set) var infoRange: Range<Int>?

    public init(data: Data) { bytes = [UInt8](data) }

    public static func parse(_ data: Data) throws -> (value: Bencode, infoRange: Range<Int>?) {
        var p = BencodeParser(data: data)
        let v = try p.parseValue(isTopLevel: true)
        guard p.pos == p.bytes.count else { throw BencodeError.trailingData }
        return (v, p.infoRange)
    }

    private mutating func parseValue(isTopLevel: Bool = false) throws -> Bencode {
        guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
        depth += 1
        defer { depth -= 1 }
        guard depth < 64 else { throw BencodeError.tooDeep }
        switch bytes[pos] {
        case UInt8(ascii: "i"):
            pos += 1
            let n = try readInteger(until: UInt8(ascii: "e"))
            return .integer(n)
        case UInt8(ascii: "l"):
            pos += 1
            var items: [Bencode] = []
            while try peek() != UInt8(ascii: "e") { items.append(try parseValue()) }
            pos += 1
            return .list(items)
        case UInt8(ascii: "d"):
            pos += 1
            var dict: [String: Bencode] = [:]
            while try peek() != UInt8(ascii: "e") {
                let keyData = try readBytes()
                let key = String(decoding: keyData, as: UTF8.self)
                let start = pos
                let value = try parseValue()
                if isTopLevel, key == "info" { infoRange = start..<pos }
                dict[key] = value
            }
            pos += 1
            return .dictionary(dict)
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return .bytes(try readBytes())
        default:
            throw BencodeError.invalidToken(offset: pos)
        }
    }

    private func peek() throws -> UInt8 {
        guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
        return bytes[pos]
    }

    private mutating func readInteger(until terminator: UInt8) throws -> Int64 {
        let start = pos
        while pos < bytes.count, bytes[pos] != terminator { pos += 1 }
        guard pos < bytes.count else { throw BencodeError.unexpectedEnd }
        let s = String(decoding: bytes[start..<pos], as: UTF8.self)
        pos += 1
        guard let n = Int64(s) else { throw BencodeError.invalidInteger(offset: start) }
        return n
    }

    private mutating func readBytes() throws -> Data {
        let length = try readInteger(until: UInt8(ascii: ":"))
        guard length >= 0, pos + Int(length) <= bytes.count else { throw BencodeError.unexpectedEnd }
        let d = Data(bytes[pos..<(pos + Int(length))])
        pos += Int(length)
        return d
    }
}

/// What the "Add torrent" sheet needs from a local .torrent file.
public struct TorrentMetainfo: Sendable, Hashable {
    public struct File: Sendable, Hashable, Identifiable {
        /// Index as qBittorrent will number it (order of appearance).
        public let index: Int
        public var id: Int { index }
        /// `/`-separated path relative to the torrent root.
        public let path: String
        public let size: Int64
    }

    public let name: String
    public let files: [File]
    public let totalSize: Int64
    public let pieceLength: Int64
    public let isPrivate: Bool
    public let comment: String?
    public let createdBy: String?
    public let creationDate: Date?
    public let trackers: [String]
    /// v1 info-hash (SHA-1 of the bencoded `info` dictionary), lowercase hex.
    public let infoHashV1: String

    public init(data: Data) throws {
        let (root, infoRange) = try BencodeParser.parse(data)
        guard let info = root["info"]?.dictionary, let infoRange else { throw BencodeError.invalidToken(offset: 0) }

        let rootName = info["name.utf-8"]?.string ?? info["name"]?.string ?? "torrent"
        name = rootName
        pieceLength = info["piece length"]?.integer ?? 0
        isPrivate = info["private"]?.integer == 1
        comment = root["comment.utf-8"]?.string ?? root["comment"]?.string
        createdBy = root["created by"]?.string
        creationDate = root["creation date"]?.integer.map { Date(timeIntervalSince1970: TimeInterval($0)) }

        var trackers: [String] = []
        if let tiers = root["announce-list"]?.list {
            for tier in tiers { trackers += tier.list?.compactMap(\.string) ?? [] }
        }
        if trackers.isEmpty, let a = root["announce"]?.string { trackers = [a] }
        self.trackers = trackers

        var files: [File] = []
        if let list = info["files"]?.list {
            // multi-file v1; BEP 47 padding files are skipped by qBittorrent's numbering too
            var index = 0
            for entry in list {
                let attr = entry["attr"]?.string ?? ""
                let pathParts = (entry["path.utf-8"] ?? entry["path"])?.list?.compactMap(\.string) ?? []
                guard !attr.contains("p") else { continue }
                files.append(File(index: index, path: pathParts.joined(separator: "/"), size: entry["length"]?.integer ?? 0))
                index += 1
            }
        } else if let length = info["length"]?.integer {
            files = [File(index: 0, path: rootName, size: length)]
        }
        self.files = files
        totalSize = files.reduce(0) { $0 + $1.size }

        let infoBytes = data.subdata(in: (data.startIndex + infoRange.lowerBound)..<(data.startIndex + infoRange.upperBound))
        infoHashV1 = Insecure.SHA1.hash(data: infoBytes).map { String(format: "%02x", $0) }.joined()
    }

    /// Multi-file torrents prefix every file with the root folder in qBittorrent.
    public var isMultiFile: Bool { files.count > 1 || files.first?.path != name }
}

/// Minimal magnet link parser.
public struct MagnetLink: Sendable, Hashable {
    public let infoHash: String?
    public let displayName: String?
    public let trackers: [String]

    public init?(_ string: String) {
        guard let c = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme?.lowercased() == "magnet" else { return nil }
        let items = c.queryItems ?? []
        let xt = items.first { $0.name == "xt" && ($0.value ?? "").hasPrefix("urn:btih:") }?.value
        infoHash = xt.map { Self.normalizeHash(String($0.dropFirst("urn:btih:".count))) }
        displayName = items.first { $0.name == "dn" }?.value
        trackers = items.filter { $0.name == "tr" }.compactMap(\.value)
        guard infoHash != nil || items.contains(where: { $0.name == "xt" }) else { return nil }
    }

    /// Hex (40 chars) stays as is; base32 (32 chars, RFC 4648) is converted to hex.
    static func normalizeHash(_ value: String) -> String {
        guard value.count == 32 else { return value.lowercased() }
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, buffer = 0
        var bytes: [UInt8] = []
        for ch in value.uppercased() {
            guard let v = alphabet.firstIndex(of: ch) else { return value.lowercased() }
            buffer = (buffer << 5) | v
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((buffer >> bits) & 0xFF))
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
