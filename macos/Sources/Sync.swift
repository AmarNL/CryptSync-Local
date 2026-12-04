import Foundation

struct SyncError: LocalizedError {
    let errorDescription: String?
    var canForce = false
    init(_ text: String, canForce: Bool = false) { errorDescription = text; self.canForce = canForce }
}

/// Brings the two folders of one pair up to date. Nothing is replaced until its new version is complete and checked.
final class Sync {
    struct Result { var changes: [String] = [], problems: [String] = [] }
    private struct Found { let path: String; let stamp: Stamp; let copyOnly: Bool }

    private let pair: Pair, password: String, names: Names, stateFile: URL
    private let plainRoot: URL, encryptedRoot: URL
    private let files = FileManager.default
    private let trash: (URL) throws -> Void
    var isStopped: () -> Bool = { false }

    init(pair: Pair, password: String, stateFile: URL,
         trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.pair = pair
        self.password = password.precomposedStringWithCanonicalMapping
        self.stateFile = stateFile
        self.trash = trash
        names = Names(style: pair.names, fileExtension: pair.fileExtension, password: password)
        plainRoot = URL(fileURLWithPath: pair.plain, isDirectory: true)
        encryptedRoot = URL(fileURLWithPath: pair.encrypted, isDirectory: true)
    }

    /// `force` allows deleting many files at once, after the user confirmed it.
    func run(force: Bool = false) throws -> Result {
        guard !password.isEmpty else { throw SyncError("There is no password for this folder.") }
        var result = Result()
        let copyOnly = Patterns(pair.copyOnly), ignore = Patterns(pair.ignore)
        let plain = try list(plainRoot, &result) { path in
            Patterns.always.matches(path) || ignore.matches(path) ? nil : (path.precomposedStringWithCanonicalMapping, copyOnly.matches(path))
        }
        let encrypted = try list(encryptedRoot, &result) { path in
            let name = self.names.decrypted(path)
            guard let real = name ?? (copyOnly.matches(path) ? path.precomposedStringWithCanonicalMapping : nil),
                  !Patterns.always.matches(real), !ignore.matches(real) else { return nil }
            return (real, name == nil)
        }
        var records = try loadRecords()
        if !force { try checkForMissingFiles(records, plain, encrypted) }

        for key in Set(plain.keys).union(encrypted.keys).union(records.keys).sorted() {
            if isStopped() { break }
            let p = plain[key], e = encrypted[key]
            let action = decide(plain: p?.stamp, encrypted: e?.stamp, last: records[key], direction: pair.direction, syncDeletions: pair.syncDeletions)
            do {
                switch action {
                case .nothing: continue
                case .forget: records[key] = nil
                case .remember: records[key] = Record(plain: p!.stamp, encrypted: e!.stamp)
                case .encrypt(let keepOld):
                    records[key] = try encrypt(p!, replacing: e, keepOld: keepOld)
                    result.changes.append("Encrypted \(p!.path)")
                case .decrypt(let keepOld):
                    let path = p?.path ?? real(e!)
                    records[key] = try decrypt(e!, to: path, replacing: p, keepOld: keepOld)
                    result.changes.append("Decrypted \(path)")
                case .trashPlain:
                    try remove(p!, in: plainRoot)
                    records[key] = nil
                    result.changes.append("Moved to the Trash: \(p!.path)")
                case .trashEncrypted:
                    try remove(e!, in: encryptedRoot)
                    records[key] = nil
                    result.changes.append("Moved the encrypted copy to the Trash: \(real(e!))")
                }
            } catch { result.problems.append("\(p?.path ?? e.map(real) ?? key): \(error.localizedDescription)") }
        }
        try files.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: stateFile, options: .atomic)
        return result
    }

    /// False when the encrypted folder already holds files that this password can't open.
    func passwordFits() throws -> Bool {
        var ignored = Result()
        let existing = try list(encryptedRoot, &ignored) { $0.lowercased().hasSuffix("." + self.pair.fileExtension) ? ($0, false) : nil }
        guard let smallest = existing.values.min(by: { $0.stamp.size < $1.stamp.size }) else { return true }
        let folder = try temporaryFolder(for: files.temporaryDirectory)
        defer { try? files.removeItem(at: folder) }
        let code = SevenZipDecrypt(encryptedRoot.appendingPathComponent(smallest.path).path, folder.appendingPathComponent("check").path, utf16(password))
        return code == kSevenZipOK && names.decrypted(smallest.path) != nil
    }

    // MARK: Finding files

    /// Keys are lowercase, because neither Macs nor Windows tell `A.txt` and `a.txt` apart.
    private func list(_ root: URL, _ result: inout Result, _ name: (String) -> (String, Bool)?) throws -> [String: Found] {
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: root.path, isDirectory: &isFolder), isFolder.boolValue else { throw SyncError("The folder \(root.path) can't be found.") }
        var problem: Error?
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let all = files.enumerator(at: root, includingPropertiesForKeys: keys, options: [.producesRelativePathURLs], errorHandler: { problem = $1; return false })
        else { throw SyncError("The folder \(root.path) can't be read.") }
        var found: [String: Found] = [:]
        for case let url as URL in all {
            guard try url.resourceValues(forKeys: Set(keys)).isRegularFile == true, let (real, copyOnly) = name(url.relativePath) else { continue }
            let file = Found(path: url.relativePath, stamp: try stamp(url), copyOnly: copyOnly)
            if let other = found[real.lowercased()] {
                result.problems.append("\(file.path): skipped, because it has the same name as \(other.path)")
            } else { found[real.lowercased()] = file }
        }
        // Without this, files in a folder we couldn't read would look deleted.
        if let problem { throw SyncError("The folder \(root.path) can't be read completely: \(problem.localizedDescription)") }
        return found
    }

    private func stamp(_ url: URL) throws -> Stamp {
        var info = stat()
        guard stat(url.path, &info) == 0 else { throw CocoaError(.fileNoSuchFile) }
        return Stamp(time: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec / 1000) / 1e6, size: info.st_size)
    }

    private func real(_ file: Found) -> String { file.copyOnly ? file.path : names.decrypted(file.path) ?? file.path }

    private func loadRecords() throws -> [String: Record] {
        guard files.fileExists(atPath: stateFile.path) else { return [:] }
        return try JSONDecoder().decode([String: Record].self, from: Data(contentsOf: stateFile))
    }

    /// A disconnected drive or a signed-out cloud service can look like an emptied folder.
    private func checkForMissingFiles(_ records: [String: Record], _ plain: [String: Found], _ encrypted: [String: Found]) throws {
        guard pair.syncDeletions else { return }
        for (here, there, root, deletes) in [(plain, encrypted, plainRoot, pair.direction != .toPlain), (encrypted, plain, encryptedRoot, pair.direction != .toEncrypted)] where deletes {
            let missing = records.keys.filter { here[$0] == nil && there[$0] != nil }.count
            if missing > 0 && here.isEmpty || missing > 10 && missing * 2 > records.count {
                throw SyncError("\(missing) files are missing from \(root.path). Nothing was changed, in case that's a mistake.", canForce: true)
            }
        }
    }

    // MARK: Changing files

    private func encrypt(_ file: Found, replacing old: Found?, keepOld: Bool) throws -> Record {
        let source = plainRoot.appendingPathComponent(file.path)
        let target = encryptedRoot.appendingPathComponent(old?.path ?? (file.copyOnly ? file.path : names.encrypted(file.path)))
        return try replace(target, old, keepOld) { new in
            if old?.copyOnly ?? file.copyOnly { try files.copyItem(at: source, to: new) } else {
                let name = (file.path as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
                try check(SevenZipEncrypt(source.path, new.path, utf16(name), utf16(password), file.stamp.size <= 100 << 20))
            }
            guard try stamp(source) == file.stamp else { throw SyncError("changed while it was being encrypted, so it will be tried again") }
            // The newest file wins on other computers. An older version that was put back must win there too.
            if let old, file.stamp.time <= old.stamp.time { try setTime(Date().timeIntervalSince1970, source) }
            try setTime(try stamp(source).time, new)
        } record: { Record(plain: try stamp(source), encrypted: $0) }
    }

    private func decrypt(_ file: Found, to path: String, replacing old: Found?, keepOld: Bool) throws -> Record {
        let source = encryptedRoot.appendingPathComponent(file.path)
        return try replace(plainRoot.appendingPathComponent(path), old, keepOld) { new in
            if file.copyOnly { try files.copyItem(at: source, to: new) } else { try check(SevenZipDecrypt(source.path, new.path, utf16(password))) }
            try setTime(file.stamp.time, new)
        } record: { Record(plain: $0, encrypted: file.stamp) }
    }

    /// Makes the new version next to the old one, and only then swaps them.
    private func replace(_ target: URL, _ old: Found?, _ keepOld: Bool, make: (URL) throws -> Void, record: (Stamp) throws -> Record) throws -> Record {
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let folder = try temporaryFolder(for: target)
        defer { try? files.removeItem(at: folder) }
        let new = folder.appendingPathComponent("new")
        try make(new)
        let time = try stamp(new).time
        if let old {
            guard try stamp(target) == old.stamp else { throw SyncError("changed during the sync, so it will be tried again") }
            if keepOld { try trash(target) }
        }
        if old != nil && !keepOld {
            _ = try files.replaceItemAt(target, withItemAt: new)
            try setTime(time, target)
        } else { try files.moveItem(at: new, to: target) }   // fails if a file has appeared there meanwhile
        return try record(try stamp(target))
    }

    private func remove(_ file: Found, in root: URL) throws {
        let url = root.appendingPathComponent(file.path)
        guard try stamp(url) == file.stamp else { throw SyncError("changed during the sync, so it wasn't deleted") }
        try trash(url)
    }

    private func temporaryFolder(for target: URL) throws -> URL {
        try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
    }

    private func setTime(_ time: Double, _ url: URL) throws {
        let whole = floor(time), micro = ((time - whole) * 1e6).rounded()
        let value = timeval(tv_sec: Int(whole), tv_usec: Int32(min(micro, 999_999)))
        guard utimes(url.path, [value, value]) == 0 else { throw SyncError("its date couldn't be set") }
    }

    private func utf16(_ text: String) -> [UInt16] { Array(text.utf16) + [0] }

    private func check(_ code: SevenZipResult) throws {
        switch code {
        case kSevenZipOK: return
        case kSevenZipCannotRead: throw SyncError("can't be read")
        case kSevenZipCannotWrite: throw SyncError("the new file couldn't be written")
        case kSevenZipDamaged: throw SyncError("the encrypted copy is damaged")
        case kSevenZipNotOneFile: throw SyncError("isn't a file made by CryptSync")
        case kSevenZipStopped: throw SyncError("stopped")
        default: throw SyncError("the encrypted copy can't be opened. It may be incomplete, or the password is different")
        }
    }
}
