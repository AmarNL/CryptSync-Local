import Foundation
import SevenZip

var failed = 0, passed = 0
func check(_ name: String, _ ok: Bool) { if ok { passed += 1 } else { failed += 1; print("FAILED: \(name)") } }

// The same examples as windows/Tests/test.cpp, so both versions agree on names.
func names(_ style: Names.Style, _ ext: String = "7z") -> Names { Names(style: style, fileExtension: ext, password: "password") }
check("hidden name", names(.hidden).encrypted("filename.txt") == "77fd5c174b90a159d0e7b9fa2e.7z")
check("hidden name back", names(.hidden).decrypted("77fd5c174b90a159d0e7b9fa2e.7z") == "filename.txt")
check("folder name", names(.hidden).encrypted("sub/filename.txt") == "77e84019/77fd5c174b90a159d0e7b9fa2e.7z")
check("short name", names(.hiddenShort).encrypted("filenam.txt") == "板浜慴殐樕榛毛时.7z")
check("short name back", names(.hiddenShort).decrypted("板浜慴殐樕槐湻槺䀮.7z") == "filename.txt")
check("visible name", names(.visible, "cryptsync").encrypted("a/b.txt") == "a/b.txt.cryptsync")
for style in Names.Style.allCases {
    for path in ["a", "ab", "abc/de f.txt", "één/ünï.doc", "日本/ファイル.txt", "no extension/x.y.z", "😀.png"] {
        check("\(style) \(path)", names(style).decrypted(names(style).encrypted(path)) == path.precomposedStringWithCanonicalMapping)
    }
    check("\(style) accents", names(style).encrypted("e\u{301}") == names(style).encrypted("\u{e9}"))
    check("\(style) other file", names(style).decrypted("photo.jpg") == nil)
}
check("wrong password", Names(style: .hidden, fileExtension: "7z", password: "other").decrypted("77fd5c174b90a159d0e7b9fa2e.7z") == nil)
check("name can't leave the folder", names(.hidden).decrypted(names(.hidden).encrypted("a").replacingOccurrences(of: ".7z", with: "/") + names(.hidden).encrypted("..")) == nil)

check("patterns", Patterns("*.log|build").matches("x/BUILD/y.txt") && Patterns("*.log").matches("a/b.LOG") && !Patterns("*.log").matches("a.txt") && !Patterns("").matches("a"))
check("always skipped", Patterns.always.matches("a/.DS_Store") && Patterns.always.matches("~$letter.docx") && !Patterns.always.matches("a/b.txt"))

var edited = Pair()
check("editing keeps the id", edited.replacing(edited, samePassword: true).id == edited.id)
check("new password starts fresh", edited.replacing(edited, samePassword: false).id != edited.id)
let before = edited; edited.names = .visible
check("new names start fresh", edited.replacing(before, samePassword: true).id != edited.id)

// Deletions only when we know the file existed on both sides.
let old = Stamp(time: 100, size: 1), new = Stamp(time: 200, size: 2), known = Record(plain: old, encrypted: old)
func rule(_ p: Stamp?, _ e: Stamp?, _ last: Record?, _ d: Direction = .both, deletions: Bool = true) -> Action { decide(plain: p, encrypted: e, last: last, direction: d, syncDeletions: deletions) }
check("unchanged", rule(old, old, known) == .nothing)
check("new file", rule(old, nil, nil) == .encrypt(keepOld: false) && rule(nil, old, nil) == .decrypt(keepOld: false))
check("deleted", rule(old, nil, known) == .trashPlain && rule(nil, old, known) == .trashEncrypted)
check("deleted but the other changed", rule(new, nil, known) == .encrypt(keepOld: false) && rule(nil, new, known) == .decrypt(keepOld: false))
check("deletions off", rule(old, nil, known, deletions: false) == .nothing && rule(nil, old, known, deletions: false) == .nothing)
check("one changed", rule(new, old, known) == .encrypt(keepOld: false) && rule(old, new, known) == .decrypt(keepOld: false))
check("both changed", rule(new, Stamp(time: 300, size: 3), known) == .decrypt(keepOld: true) && rule(Stamp(time: 300, size: 3), new, known) == .encrypt(keepOld: true))
check("both changed at the same moment", rule(new, Stamp(time: 201, size: 2), known) == .decrypt(keepOld: true))
check("first sync", rule(old, old, nil) == .remember && rule(old, new, nil) == .decrypt(keepOld: true))
check("only to encrypted", rule(old, nil, known, .toEncrypted) == .encrypt(keepOld: false) && rule(nil, old, nil, .toEncrypted) == .nothing && rule(old, new, known, .toEncrypted) == .nothing)
check("only to plain", rule(nil, old, known, .toPlain) == .decrypt(keepOld: false) && rule(old, nil, nil, .toPlain) == .nothing && rule(new, old, known, .toPlain) == .nothing)

// Real folders and files.
let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("cryptsync-tests-\(getpid())")
defer { try? fm.removeItem(at: root) }
var trashed: [String] = []
func put(_ path: String, _ text: String, age: Double = 0) {
    let url = root.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: url)
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
}
func text(_ path: String) -> String? { (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) } }
func exists(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }
/// `computer` stands for one Mac, with its own plain folder. They share the encrypted folder.
func sync(_ computer: String = "one", password: String = "pässword", style: Names.Style = .hidden) -> Sync {
    for folder in [computer, "cloud"] { try! fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true) }
    var pair = Pair()
    (pair.plain, pair.encrypted, pair.names, pair.copyOnly) = (root.appendingPathComponent(computer).path, root.appendingPathComponent("cloud").path, style, "*.open")
    return Sync(pair: pair, password: password, stateFile: root.appendingPathComponent("state/\(computer).json")) {
        trashed.append($0.lastPathComponent); try fm.removeItem(at: $0)
    }
}
func run(_ s: Sync, force: Bool = false) -> Sync.Result { do { return try s.run(force: force) } catch { return .init(changes: [], problems: ["\(error.localizedDescription)"]) } }
func cloud(_ path: String) -> String { "cloud/" + Names(style: .hidden, fileExtension: "cryptsync", password: "pässword").encrypted(path) }

put("one/letter.txt", "hello", age: 1000); put("one/sub/été.txt", "summer", age: 900); put("one/empty", "", age: 800); put("one/page.open", "public"); put("one/.DS_Store", "x")
var r = run(sync())
check("first run \(r)", r.changes.count == 4 && r.problems.isEmpty)
check("encrypted", exists(cloud("letter.txt")) && text(cloud("letter.txt"))?.contains("hello") == false)
check("copied without encryption", text("cloud/page.open") == "public")
check("second run does nothing", run(sync()).changes.isEmpty)
r = run(sync("two"))
check("other computer \(r)", text("two/letter.txt") == "hello" && text("two/sub/été.txt") == "summer" && text("two/empty") == "" && text("two/page.open") == "public" && !exists("two/.DS_Store"))
check("right password", (try? sync().passwordFits()) == true)
check("wrong password", (try? sync(password: "nope").passwordFits()) == false)

put("two/letter.txt", "changed", age: 10)
_ = run(sync("two")); r = run(sync())
check("change comes back \(r)", text("one/letter.txt") == "changed" && trashed.isEmpty)

put("one/letter.txt", "older version put back", age: 5000)
_ = run(sync()); _ = run(sync("two"))
check("older version put back wins", text("one/letter.txt") == "older version put back" && text("two/letter.txt") == "older version put back")

put("one/letter.txt", "from one", age: 5); put("two/letter.txt", "from two", age: -20)
_ = run(sync()); _ = run(sync("two")); _ = run(sync())
check("both changed: newest wins, the other is in the Trash", text("one/letter.txt") == "from two" && text("two/letter.txt") == "from two" && trashed.count == 1)

// A damaged or half-downloaded copy must never harm the original.
let whole = try! Data(contentsOf: root.appendingPathComponent(cloud("letter.txt")))
for (name, data) in [("cut off", whole.prefix(whole.count / 2)), ("flipped", Data(whole.enumerated().map { $0 == 40 ? $1 ^ 0xff : $1 })), ("empty", Data())] {
    try! data.write(to: root.appendingPathComponent(cloud("letter.txt")))
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: root.appendingPathComponent(cloud("letter.txt")).path)
    r = run(sync())
    check("\(name) copy is refused \(r)", r.problems.count == 1 && text("one/letter.txt") == "from two")
}
try! whole.write(to: root.appendingPathComponent(cloud("letter.txt")))
_ = run(sync())

trashed = []
try! fm.removeItem(at: root.appendingPathComponent("one/empty"))
_ = run(sync()); _ = run(sync("two"))
check("deletion goes to the Trash on both sides", !exists(cloud("empty")) && !exists("two/empty") && trashed.count == 2)

try! fm.moveItem(at: root.appendingPathComponent("cloud"), to: root.appendingPathComponent("away"))
r = run(sync())
check("emptied cloud folder deletes nothing \(r)", r.problems.count == 1 && text("one/letter.txt") == "from two")
try! fm.removeItem(at: root.appendingPathComponent("cloud")); try! fm.moveItem(at: root.appendingPathComponent("away"), to: root.appendingPathComponent("cloud"))
check("and works again", run(sync()).problems.isEmpty)

let big = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 2654435761 >> 13) })
try! big.write(to: root.appendingPathComponent("one/big.bin"))
_ = run(sync()); _ = run(sync("two"))
check("large file", (try? Data(contentsOf: root.appendingPathComponent("two/big.bin"))) == big)

// `tests make <folder>` writes a file for the Windows tests, `tests read <folder>` reads the ones made on Windows and a Mac.
if CommandLine.arguments.count == 3 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[2]), password = Array("pässword €".utf16) + [0]
    if CommandLine.arguments[1] == "make" {
        let source = root.appendingPathComponent("source"); try! Data("Made on a Mac".utf8).write(to: source)
        check("make", SevenZipEncrypt(source.path, folder.appendingPathComponent("made-on-mac.cryptsync").path, Array("été.txt".utf16) + [0], password, true) == kSevenZipOK)
    } else {
        for (file, expected) in [("made-on-windows", "Made on Windows"), ("made-on-mac", "Made on a Mac")] {
            let out = root.appendingPathComponent(file)
            check("read \(file)", SevenZipDecrypt(folder.appendingPathComponent(file + ".cryptsync").path, out.path, password) == kSevenZipOK && text(file) == expected)
        }
    }
}
print("\(passed) checks passed, \(failed) failed")
try? fm.removeItem(at: root)
exit(failed == 0 ? 0 : 1)
