import Foundation
import SevenZip

/// Turns file names into the names used in the encrypted folder, and back. Gives the same names as CryptSync on Windows.
struct Names {
    enum Style: String, Codable, CaseIterable { case visible, hidden, hiddenShort }

    let style: Style
    let fileExtension: String   // "cryptsync" or "7z"
    private let key: [UInt8]

    init(style: Style, fileExtension: String, password: String) {
        self.style = style
        self.fileExtension = fileExtension
        let bytes = password.precomposedStringWithCanonicalMapping.utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }
        var hash = [UInt8](repeating: 0, count: 16)
        SevenZipMD5(bytes, bytes.count, &hash)
        key = hash
    }

    func encrypted(_ path: String) -> String {
        let path = path.precomposedStringWithCanonicalMapping
        guard style != .visible else { return path + "." + fileExtension }
        return path.split(separator: "/").map { part in
            let bytes = cipher(Array("*\(part)".utf8))
            return style == .hidden ? bytes.map { String(format: "%02x", $0) }.joined() : Base4K.encode(bytes)
        }.joined(separator: "/") + "." + fileExtension
    }

    /// Nil when the file wasn't made by CryptSync with these settings.
    func decrypted(_ path: String) -> String? {
        let ending = "." + fileExtension
        guard path.lowercased().hasSuffix(ending), path.count > ending.count else { return nil }
        let path = String(path.dropLast(ending.count))
        guard style != .visible else { return path.hasSuffix("/") ? nil : path.precomposedStringWithCanonicalMapping }
        var parts = path.split(separator: "/").map(String.init)
        for (i, part) in parts.enumerated() {
            if let name = plainName(part) { parts[i] = name } else if i == parts.count - 1 { return nil }
        }
        return parts.joined(separator: "/").precomposedStringWithCanonicalMapping
    }

    private func plainName(_ part: String) -> String? {
        guard let bytes = style == .hidden ? Self.hex(part) : Base4K.decode(part),
              let name = String(bytes: cipher(bytes), encoding: .utf8), name.hasPrefix("*") else { return nil }
        let result = String(name.dropFirst())
        // A damaged or hostile name must never lead outside the folder.
        return result.isEmpty || result == "." || result == ".." || result.contains("/") || result.contains("\0") ? nil : result
    }

    private static func hex(_ text: String) -> [UInt8]? {
        let digits = text.compactMap(\.hexDigitValue)
        guard digits.count == text.count, digits.count % 2 == 0 else { return nil }
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
    }

    /// RC4, because that's what existing CryptSync folders use. It only hides names; file contents use AES-256.
    private func cipher(_ data: [UInt8]) -> [UInt8] {
        var s = (0...255).map(UInt8.init), i = 0, j = 0
        for n in 0..<256 { j = (j + Int(s[n]) + Int(key[n % key.count])) & 255; s.swapAt(n, j) }
        j = 0
        return data.map { byte in
            i = (i + 1) & 255; j = (j + Int(s[i])) & 255
            s.swapAt(i, j)
            return byte ^ s[(Int(s[i]) + Int(s[j])) & 255]
        }
    }
}

/// Packs 12 bits in each character, so hidden names stay short. Same as shared/base4k.
enum Base4K {
    private static let start = 0x6000, oldStart = 0x5000, size = 0x5000, lastStart = 0x4000

    static func encode(_ bytes: [UInt8]) -> String {
        var nibbles = bytes.flatMap { [Int($0 >> 4), Int($0 & 15)] }[...], codes: [Int] = []
        while nibbles.count >= 3 {
            codes.append(start + nibbles.prefix(3).reduce(0) { $0 << 4 | $1 })
            nibbles = nibbles.dropFirst(3)
        }
        if !nibbles.isEmpty { codes.append(lastStart + nibbles.reduce(0) { $0 << 4 | $1 }) }
        return String(decoding: codes.map(UInt16.init), as: UTF16.self)
    }

    static func decode(_ text: String) -> [UInt8]? { decode(text, start) ?? decode(text, oldStart) }

    private static func decode(_ text: String, _ start: Int) -> [UInt8]? {
        let codes = text.utf16.map(Int.init)
        var nibbles: [Int] = []
        for (i, code) in codes.enumerated() {
            if code >= start, code < start + size {
                let value = code - start
                guard value < 0x1000 else { return nil }
                nibbles += [value >> 8, value >> 4 & 15, value & 15]
            } else if i == codes.count - 1, code >= lastStart, code < lastStart + 0x100 {
                let value = code - lastStart
                nibbles += nibbles.count % 2 == 0 ? [value >> 4, value & 15] : [value & 15]
            } else { return nil }
        }
        guard !nibbles.isEmpty, nibbles.count % 2 == 0 else { return nil }
        return stride(from: 0, to: nibbles.count, by: 2).map { UInt8(nibbles[$0] << 4 | nibbles[$0 + 1]) }
    }
}
