import Foundation
import SevenZip

// The Linux program. It works by itself in a terminal, and the window (cryptsync-local-window) uses it too.

let help = """
CryptSync Local keeps an encrypted copy of a folder in sync.

  cryptsync-local add <folder> <encrypted folder> [--names hidden|hiddenShort|visible] [--type cryptsync|7z]
  cryptsync-local list
  cryptsync-local remove <number>     stops syncing, your files stay
  cryptsync-local sync                syncs once
  cryptsync-local run                 keeps syncing, checks every 15 seconds

If you also use CryptSync on Windows or a Mac, choose the same password, names and type there.
"""

struct Settings: Codable { var pairs: [Pair] = [], passwords: [String: String] = [:] }
struct Status: Codable { var text = "Waiting", isProblem = false, canForce = false }
struct Report: Codable { var status: [String: Status] = [:], activity: [String] = [] }
struct Overview: Codable { var pairs: [Pair], report: Report, new: Pair }
struct Change: Codable { var pair: Pair, password: String? }   // no password: keep the one we have

let files = FileManager.default, environment = ProcessInfo.processInfo.environment
func appFolder(_ variable: String, _ usual: String) throws -> URL {
    let base = environment[variable].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? files.homeDirectoryForCurrentUser.appendingPathComponent(usual)
    let folder = base.appendingPathComponent("cryptsync-local")
    try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return folder
}

/// Files only you can read, because the settings hold your passwords.
func load<T: Decodable>(_ url: URL, _ empty: T) throws -> T {
    files.fileExists(atPath: url.path) ? try JSONDecoder().decode(T.self, from: Data(contentsOf: url)) : empty
}
func save<T: Encodable>(_ value: T, _ url: URL) throws {
    let new = url.appendingPathExtension("new")
    try? files.removeItem(at: new)
    guard files.createFile(atPath: new.path, contents: try JSONEncoder().encode(value), attributes: [.posixPermissions: 0o600]),
          rename(new.path, url.path) == 0 else { throw SyncError("\(url.path) couldn't be saved.") }
}

/// Nil when `wait` is false and another CryptSync Local already holds this lock.
func lock(_ name: String, wait: Bool = true) throws -> Int32? {
    let file = open(try appFolder("XDG_DATA_HOME", ".local/share").appendingPathComponent(name + ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard file >= 0 else { throw SyncError("The lock file couldn't be opened.") }
    if flock(file, LOCK_EX | (wait ? 0 : LOCK_NB)) == 0 { return file }
    close(file)
    return nil
}

let settingsFile = try appFolder("XDG_CONFIG_HOME", ".config").appendingPathComponent("settings.json")
let data = try appFolder("XDG_DATA_HOME", ".local/share"), reportFile = data.appendingPathComponent("report.json")
func stateFile(_ id: UUID) -> URL { data.appendingPathComponent("\(id.uuidString).json") }

func changeSettings(_ change: (inout Settings) throws -> Void) throws {
    let held = try lock("settings")
    defer { if let held { close(held) } }
    var settings = try load(settingsFile, Settings())
    try change(&settings)
    try save(settings, settingsFile)
}

func store(_ change: Change) throws {
    try changeSettings { settings in
        let pair = change.pair, i = settings.pairs.firstIndex { $0.id == pair.id }, oldPassword = settings.passwords[pair.id.uuidString]
        let password = change.password ?? oldPassword ?? ""
        if let problem = pair.problem(others: settings.pairs) { throw SyncError(problem) }
        if password.isEmpty { throw SyncError("Enter a password.") }
        let new = pair.replacing(i.map { settings.pairs[$0] }, samePassword: password == oldPassword)
        // Turning a folder on or off must also work while its drive is disconnected.
        if i == nil || new.id != pair.id, try !Sync(pair: pair, password: password, stateFile: stateFile(new.id)).passwordFits() {
            throw SyncError("The encrypted folder already has files that can't be opened with this password and these name settings.")
        }
        if new.id != pair.id { forget(pair.id, &settings) }
        settings.passwords[new.id.uuidString] = password
        if let i { settings.pairs[i] = new } else { settings.pairs.append(new) }
    }
}

func forget(_ id: UUID, _ settings: inout Settings) {
    settings.passwords[id.uuidString] = nil
    try? files.removeItem(at: stateFile(id))
}

/// Returns false if something couldn't be synced. `force` is the folder that may delete many files at once.
@discardableResult func syncAll(force: String? = nil, quiet: Bool = false) throws -> Bool {
    let held = try lock("sync")
    defer { if let held { close(held) } }
    let settings = try load(settingsFile, Settings())
    var report = (try? load(reportFile, Report())) ?? Report(), fine = true
    let clock = DateFormatter()
    clock.dateFormat = "HH:mm"
    for pair in settings.pairs where pair.enabled {
        let id = pair.id.uuidString, time = clock.string(from: Date())
        var lines: [String]
        do {
            let result = try Sync(pair: pair, password: settings.passwords[id] ?? "", stateFile: stateFile(pair.id)).run(force: force == id)
            let count = result.problems.count
            report.status[id] = Status(text: count == 0 ? "Up to date at \(time)" : "\(count) file\(count == 1 ? "" : "s") not synced. See Activity.", isProblem: count > 0)
            lines = result.changes + result.problems.map { "Problem: \($0)" }
            fine = fine && count == 0
        } catch {
            report.status[id] = Status(text: error.localizedDescription, isProblem: true, canForce: (error as? SyncError)?.canForce ?? false)
            lines = ["Problem: \(error.localizedDescription)"]
            fine = false
        }
        lines = lines.map { "\(time)  \($0)" }
        if !quiet { lines.forEach { print($0) } }
        // The same problem every 15 seconds would push everything else out of the list.
        report.activity = Array((lines.filter { !$0.contains("Problem: ") || !report.activity.prefix(100).map { $0.dropFirst(5) }.contains($0.dropFirst(5)) }.reversed() + report.activity).prefix(500))
    }
    report.status = report.status.filter { status in settings.pairs.contains { $0.id.uuidString == status.key } }
    try save(report, reportFile)
    return fine
}

func option(_ name: String, _ arguments: inout [String]) throws -> String? {
    guard let i = arguments.firstIndex(of: name) else { return nil }
    guard i + 1 < arguments.count else { throw SyncError("\(name) needs a value.") }
    defer { arguments.removeSubrange(i...(i + 1)) }
    return arguments[i + 1]
}

func main(_ given: [String]) throws {
    var arguments = given
    switch arguments.isEmpty ? "help" : arguments.removeFirst() {
    case "add":
        var pair = Pair()
        if let names = try option("--names", &arguments) {
            guard let style = Names.Style(rawValue: names) else { throw SyncError("--names must be hidden, hiddenShort or visible.") }
            pair.names = style
        }
        if let type = try option("--type", &arguments) {
            guard ["cryptsync", "7z"].contains(type) else { throw SyncError("--type must be cryptsync or 7z.") }
            pair.fileExtension = type
        }
        guard arguments.count == 2 else { throw SyncError(help) }
        (pair.plain, pair.encrypted) = (URL(fileURLWithPath: arguments[0]).path, URL(fileURLWithPath: arguments[1]).path)
        let password: String
        if isatty(0) == 1 {
            print("Without this password nobody can open the encrypted files, including you.")
            password = String(cString: getpass("Password: "))
            guard password == String(cString: getpass("Again: ")) else { throw SyncError("The passwords are different.") }
        } else { password = readLine() ?? "" }
        try store(Change(pair: pair, password: password))
        print("Added. Run `cryptsync-local run` to keep it in sync. It also starts by itself when you log in to your desktop.")
    case "list":
        let report = try load(reportFile, Report())
        for (i, pair) in try load(settingsFile, Settings()).pairs.enumerated() {
            print("\(i + 1). \(pair.plain) -> \(pair.encrypted)\n   \(pair.enabled ? (report.status[pair.id.uuidString] ?? Status()).text : "Off")")
        }
    case "remove":
        try changeSettings { settings in
            let i = arguments.first.flatMap { text in settings.pairs.firstIndex { $0.id.uuidString == text } ?? Int(text).map { $0 - 1 } }
            guard let i, settings.pairs.indices.contains(i) else { throw SyncError("There is no folder with that number. See `cryptsync-local list`.") }
            forget(settings.pairs.remove(at: i).id, &settings)
        }
    case "sync":
        if try !syncAll(force: option("--force", &arguments)) { exit(1) }
    case "run":
        guard try lock("run", wait: false) != nil else { return }   // already running
        while try !load(settingsFile, Settings()).pairs.isEmpty {
            do { try syncAll(quiet: true) } catch { FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8)) }
            sleep(15)
        }
    // The two below are for the window.
    case "overview":
        let all = Overview(pairs: try load(settingsFile, Settings()).pairs, report: (try? load(reportFile, Report())) ?? Report(), new: Pair())
        print(String(decoding: try JSONEncoder().encode(all), as: UTF8.self))
    case "store":
        try store(JSONDecoder().decode(Change.self, from: FileHandle.standardInput.readDataToEndOfFile()))
    default: print(help)
    }
}

do { try main(Array(CommandLine.arguments.dropFirst())) } catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
