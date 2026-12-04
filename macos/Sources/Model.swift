import AppKit
import Security
import ServiceManagement

/// Passwords are kept in the Mac's Keychain, never in the settings file.
enum Keychain {
    private static func query(_ id: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "CryptSync Local", kSecAttrAccount: id.uuidString]
    }
    static func password(_ id: UUID) -> String? {
        var item: CFTypeRef?
        let all = query(id).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(all as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
    static func save(_ password: String, _ id: UUID) -> Bool {
        remove(id)
        return SecItemAdd(query(id).merging([kSecValueData: Data(password.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    static func remove(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }
}

/// Calls back shortly after something changes in one of the folders.
final class Watcher {
    private var stream: FSEventStreamRef?
    private let changed: () -> Void

    init(_ folders: [String], _ changed: @escaping () -> Void) {
        self.changed = changed
        guard !folders.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue().changed() },
                                     &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2, 0)
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}

final class Model: ObservableObject {
    struct Status { var text = "Waiting", isProblem = false, canForce = false }

    @Published private(set) var pairs: [Pair] = []
    @Published private(set) var status: [UUID: Status] = [:]
    @Published private(set) var activity: [String] = []
    @Published private(set) var busy = false
    @Published var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet { UserDefaults.standard.set(paused, forKey: "paused"); SevenZipSetStopped(paused); if !paused { syncAll() } }
    }

    private let queue = DispatchQueue(label: "sync")
    private var watcher: Watcher?, timer: Timer?, again = false
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CryptSync Local")

    init() {
        if let data = UserDefaults.standard.data(forKey: "pairs"), let saved = try? JSONDecoder().decode([Pair].self, from: data) { pairs = saved }
        SevenZipSetStopped(paused)
        watch()
        // Some network drives don't report changes, so look every five minutes too.
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.syncAll() }
        syncAll()
    }

    // MARK: Folders

    /// Calls back with what's wrong, or nil once the folder is saved.
    func save(_ pair: Pair, password: String, _ done: @escaping (String?) -> Void) {
        if let problem = problem(pair, password) { return done(problem) }
        queue.async { [self] in
            SevenZipSetStopped(false)   // also check the password while paused
            let fits = Result { try Sync(pair: pair, password: password, stateFile: stateFile(pair.id)).passwordFits() }
            DispatchQueue.main.async { [self] in
                switch fits {
                case .failure(let error): done(error.localizedDescription)
                case .success(false): done("The encrypted folder already has files that can't be opened with this password and these name settings.")
                case .success(true):
                    guard Keychain.save(password, pair.id) else { return done("The password couldn't be saved in your Keychain.") }
                    let old = pairs.first { $0.id == pair.id }
                    // What we remember about other folders, or other names, says nothing about these.
                    if let old, old.plain != pair.plain || old.encrypted != pair.encrypted || old.names != pair.names || old.fileExtension != pair.fileExtension {
                        try? FileManager.default.removeItem(at: stateFile(pair.id))
                    }
                    if let i = pairs.firstIndex(where: { $0.id == pair.id }) { pairs[i] = pair } else { pairs.append(pair) }
                    store()
                    done(nil)
                }
            }
        }
    }

    private func problem(_ pair: Pair, _ password: String) -> String? {
        if pair.plain.isEmpty || pair.encrypted.isEmpty { return "Choose both folders." }
        if password.isEmpty { return "Enter a password." }
        func path(_ text: String) -> String { URL(fileURLWithPath: text).resolvingSymlinksInPath().path.lowercased() + "/" }
        func overlap(_ a: String, _ b: String) -> Bool { path(a).hasPrefix(path(b)) || path(b).hasPrefix(path(a)) }
        if overlap(pair.plain, pair.encrypted) { return "One folder can't be inside the other." }
        for other in pairs where other.id != pair.id {
            if overlap(pair.encrypted, other.encrypted) || overlap(pair.encrypted, other.plain) || overlap(pair.plain, other.encrypted) {
                return "These folders overlap with a folder you already added."
            }
        }
        return nil
    }

    func remove(_ pair: Pair) {
        let alert = NSAlert()
        alert.messageText = "Stop syncing this folder?"
        alert.informativeText = "Your files stay in both folders. The password is removed from this Mac's Keychain, so make sure you know it."
        alert.addButton(withTitle: "Stop Syncing")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        pairs.removeAll { $0.id == pair.id }
        Keychain.remove(pair.id)
        try? FileManager.default.removeItem(at: stateFile(pair.id))
        store()
    }

    func setEnabled(_ on: Bool, _ pair: Pair) {
        guard let i = pairs.firstIndex(where: { $0.id == pair.id }) else { return }
        pairs[i].enabled = on
        store()
    }

    private func store() {
        UserDefaults.standard.set(try? JSONEncoder().encode(pairs), forKey: "pairs")
        watch()
        syncAll()
    }

    private func watch() { watcher = Watcher(pairs.filter(\.enabled).flatMap { [$0.plain, $0.encrypted] }) { [weak self] in self?.syncAll() } }
    private func stateFile(_ id: UUID) -> URL { support.appendingPathComponent("\(id.uuidString).json") }

    // MARK: Syncing

    func syncAll() {
        guard !paused else { return }
        if busy { again = true; return }
        start(pairs.filter(\.enabled), force: false)
    }

    func forceSync(_ pair: Pair) {
        guard !busy, !paused else { return }
        let alert = NSAlert()
        alert.messageText = "Delete the same files from the other folder?"
        alert.informativeText = (status[pair.id]?.text ?? "") + "\n\nIf you continue, their copies in the other folder go to the Trash."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { start([pair], force: true) }
    }

    private func start(_ list: [Pair], force: Bool) {
        guard !list.isEmpty else { return }
        busy = true
        queue.async { [self] in
            for pair in list {
                let outcome = Result { () -> Sync.Result in
                    guard let password = Keychain.password(pair.id) else { throw SyncError("The password isn't in your Keychain. Edit this folder to enter it again.") }
                    let sync = Sync(pair: pair, password: password, stateFile: stateFile(pair.id))
                    sync.isStopped = { [weak self] in self?.paused ?? true }
                    return try sync.run(force: force)
                }
                DispatchQueue.main.async { self.report(pair, outcome) }
            }
            DispatchQueue.main.async { [self] in
                busy = false
                if again { again = false; syncAll() }
            }
        }
    }

    private func report(_ pair: Pair, _ outcome: Result<Sync.Result, Error>) {
        let time = Date().formatted(date: .omitted, time: .shortened)
        switch outcome {
        case .success(let result):
            let count = result.problems.count
            status[pair.id] = Status(text: count == 0 ? "Up to date at \(time)" : "\(count) file\(count == 1 ? "" : "s") not synced. See Activity.", isProblem: count > 0)
            log((result.changes + result.problems.map { "Problem: \($0)" }).map { "\(time)  \($0)" })
        case .failure(let error):
            status[pair.id] = Status(text: error.localizedDescription, isProblem: true, canForce: (error as? SyncError)?.canForce ?? false)
            log(["\(time)  Problem: \(error.localizedDescription)"])
        }
    }

    private func log(_ lines: [String]) { activity = Array((lines.reversed() + activity).prefix(500)) }
    var hasProblem: Bool { pairs.contains { $0.enabled && status[$0.id]?.isProblem == true } }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister(); objectWillChange.send() }
    }
}
