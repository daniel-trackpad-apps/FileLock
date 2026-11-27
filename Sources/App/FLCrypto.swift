import Foundation
import CryptoKit

enum FLError: LocalizedError {
    case badFormat, wrongKey, corrupted
    case io(String)

    var errorDescription: String? {
        switch self {
        case .badFormat: return "This is not a valid locked file."
        case .wrongKey: return "This file was locked with a different encryption key (from another Mac, or before a key restore)."
        case .corrupted: return "The locked file is damaged or truncated."
        case .io(let s): return s
        }
    }
}

/// Format: header (FLK1 | key id 8 | type 1 | chunk size 4) followed by encrypted chunks
/// Each chunk: [last flag 1][length 4][AES-GCM combined]
enum FLCrypto {
    static let magic: [UInt8] = Array("FLK1".utf8)
    static let chunkSize = 1 << 20
    static let headerLen = 17

    struct Header {
        let raw: Data
        let keyID: Data
        let isDir: Bool
        let chunkSize: Int
    }

    static func keyID(_ key: SymmetricKey) -> Data {
        let d = key.withUnsafeBytes { Data($0) }
        return Data(SHA256.hash(data: d).prefix(8))
    }

    static func makeHeader(key: SymmetricKey, isDir: Bool) -> Data {
        var h = Data(magic)
        h.append(keyID(key))
        h.append(isDir ? 1 : 0)
        h.append(be32(UInt32(chunkSize)))
        return h
    }

    static func be32(_ v: UInt32) -> Data {
        Data([UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)])
    }

    static func parseHeader(_ h: Data) throws -> Header {
        let b = [UInt8](h)
        guard b.count == headerLen, Array(b[0..<4]) == magic else { throw FLError.badFormat }
        let kid = Data(b[4..<12])
        let isDir = b[12] == 1
        let cs = Int(UInt32(b[13]) << 24 | UInt32(b[14]) << 16 | UInt32(b[15]) << 8 | UInt32(b[16]))
        guard cs > 0, cs <= 64 << 20 else { throw FLError.badFormat }
        return Header(raw: Data(b), keyID: kid, isDir: isDir, chunkSize: cs)
    }

    static func readHeader(_ url: URL) throws -> Header {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let d = try h.read(upToCount: headerLen) ?? Data()
        return try parseHeader(d)
    }

    static func aad(_ header: Data, _ index: UInt64, _ last: Bool) -> Data {
        var d = header
        for i in (0..<8).reversed() { d.append(UInt8((index >> (UInt64(i) * 8)) & 0xff)) }
        d.append(last ? 1 : 0)
        return d
    }

    static func encrypt(src: URL, dst: URL, isDir: Bool, key: SymmetricKey) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        guard fm.createFile(atPath: dst.path, contents: nil) else {
            throw FLError.io("Can’t create the locked file in this folder.")
        }
        let input = try FileHandle(forReadingFrom: src)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: dst)
        defer { try? output.close() }

        let header = makeHeader(key: key, isDir: isDir)
        try output.write(contentsOf: header)

        var index: UInt64 = 0
        var current = try input.read(upToCount: chunkSize) ?? Data()
        while true {
            let done: Bool = try autoreleasepool {
                let next = current.count == chunkSize ? (try input.read(upToCount: chunkSize) ?? Data()) : Data()
                let last = next.isEmpty
                let sealed = try AES.GCM.seal(current, using: key, authenticating: aad(header, index, last))
                guard let combined = sealed.combined else { throw FLError.corrupted }
                var rec = Data([last ? 1 : 0])
                rec.append(be32(UInt32(combined.count)))
                rec.append(combined)
                try output.write(contentsOf: rec)
                current = next
                return last
            }
            if done { break }
            index += 1
        }
        try output.synchronize()
    }

    @discardableResult
    static func decrypt(src: URL, dst: URL, key: SymmetricKey) throws -> Header {
        let fm = FileManager.default
        let input = try FileHandle(forReadingFrom: src)
        defer { try? input.close() }
        let hdata = try input.read(upToCount: headerLen) ?? Data()
        let header = try parseHeader(hdata)
        guard header.keyID == keyID(key) else { throw FLError.wrongKey }

        try? fm.removeItem(at: dst)
        guard fm.createFile(atPath: dst.path, contents: nil) else {
            throw FLError.io("Can’t write the opened file.")
        }
        let output = try FileHandle(forWritingTo: dst)
        defer { try? output.close() }

        var index: UInt64 = 0
        while true {
            let done: Bool = try autoreleasepool {
                guard let pre = try input.read(upToCount: 5), pre.count == 5 else { throw FLError.corrupted }
                let p = [UInt8](pre)
                let last = p[0] == 1
                let len = Int(UInt32(p[1]) << 24 | UInt32(p[2]) << 16 | UInt32(p[3]) << 8 | UInt32(p[4]))
                guard len >= 28, len <= header.chunkSize + 28 else { throw FLError.corrupted }
                guard let body = try input.read(upToCount: len), body.count == len else { throw FLError.corrupted }
                let plain: Data
                do {
                    let box = try AES.GCM.SealedBox(combined: body)
                    plain = try AES.GCM.open(box, using: key, authenticating: aad(header.raw, index, last))
                } catch {
                    throw FLError.corrupted
                }
                try output.write(contentsOf: plain)
                return last
            }
            if done { break }
            index += 1
        }
        try output.synchronize()
        return header
    }
}
