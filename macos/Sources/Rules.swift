import Foundation

enum Direction: String, Codable, CaseIterable { case both, toEncrypted, toPlain }

/// A folder you work in, and the folder that holds its encrypted copy.
struct Pair: Codable, Identifiable, Equatable {
    var id = UUID()
    var plain = ""
    var encrypted = ""
    var enabled = true
    var names = Names.Style.hidden
    var fileExtension = "cryptsync"
    var direction = Direction.both
    var syncDeletions = true
    var ignore = ""      // patterns such as *.log|build
    var copyOnly = ""    // files that go into the encrypted folder without encryption
}

/// What a file looked like. Time is in seconds.
struct Stamp: Codable, Equatable {
    var time: Double
    var size: Int64

    /// Cloud services may round a file's time, so small differences don't count.
    func isClose(to other: Stamp) -> Bool { abs(time - other.time) <= 2 }
}

/// Both files as they were after the last sync. This is how we know a missing file was deleted and isn't new.
struct Record: Codable, Equatable { var plain, encrypted: Stamp }

enum Action: Equatable {
    case nothing, remember, forget
    /// `keepOld`: both files changed, so the one that gets replaced goes to the Trash.
    case encrypt(keepOld: Bool), decrypt(keepOld: Bool)
    case trashPlain, trashEncrypted
}

func decide(plain: Stamp?, encrypted: Stamp?, last: Record?, direction: Direction, syncDeletions: Bool) -> Action {
    let up = direction != .toPlain, down = direction != .toEncrypted
    let plainChanged = plain != last?.plain
    let encryptedChanged = last.map { old in encrypted.map { !$0.isClose(to: old.encrypted) || $0.size != old.encrypted.size } ?? true } ?? true

    switch (plain, encrypted) {
    case (nil, nil): return .forget
    case let (plain?, encrypted?):
        if last != nil {
            if !plainChanged && !encryptedChanged { return .nothing }
            if !encryptedChanged { return up ? .encrypt(keepOld: false) : .nothing }
            if !plainChanged { return down ? .decrypt(keepOld: false) : .nothing }
        } else if plain.isClose(to: encrypted) { return .remember }
        if plain.time > encrypted.time { return up ? .encrypt(keepOld: true) : .nothing }
        return down ? .decrypt(keepOld: true) : .nothing
    case (_?, nil):
        if last == nil || plainChanged || !down { return up ? .encrypt(keepOld: false) : .nothing }
        return syncDeletions ? .trashPlain : .nothing
    case (nil, _?):
        if last == nil || encryptedChanged || !up { return down ? .decrypt(keepOld: false) : .nothing }
        return syncDeletions ? .trashEncrypted : .nothing
    }
}

/// Patterns such as `*.log|build`, matched against the whole path and each part of it. Capitals don't matter.
struct Patterns {
    private let patterns: [String]
    init(_ text: String) {
        patterns = text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "[", with: "\\[") }.filter { !$0.isEmpty }
    }
    func matches(_ path: String) -> Bool {
        let path = path.lowercased()
        let candidates = [path] + path.split(separator: "/").map(String.init)
        return patterns.contains { pattern in candidates.contains { fnmatch(pattern, $0, 0) == 0 } }
    }
    /// The first line is what Windows CryptSync always skips. The second is what macOS makes by itself.
    static let always = Patterns("*.tmp*|~*.*|thumbs.db|desktop.ini" + "|.ds_store|._*|.trash*|.fseventsd|.spotlight-v100|icon\r|*.sb-*")
}
