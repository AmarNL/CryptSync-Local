import Foundation

// The few things that Macs and Linux do differently with files.

#if os(Linux)

/// Follows the freedesktop.org rules, so the file shows up in the Trash and can be put back from there.
func moveToTrash(_ url: URL) throws {
    let files = FileManager.default
    let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) } ?? files.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
    let trash = data.appendingPathComponent("Trash"), info = trash.appendingPathComponent("info"), contents = trash.appendingPathComponent("files")
    for folder in [info, contents] { try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    var name = url.lastPathComponent, number = 1
    func taken(_ name: String) -> Bool { files.fileExists(atPath: contents.appendingPathComponent(name).path) || files.fileExists(atPath: info.appendingPathComponent(name + ".trashinfo").path) }
    while taken(name) { number += 1; name = "\(number) \(url.lastPathComponent)" }

    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    let path = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
    let note = info.appendingPathComponent(name + ".trashinfo")
    try Data("[Trash Info]\nPath=\(path)\nDeletionDate=\(date.string(from: Date()))\n".utf8).write(to: note)
    do { try files.moveItem(at: url, to: contents.appendingPathComponent(name)) } catch { try? files.removeItem(at: note); throw error }
}

/// A folder on the same drive as `target`. Its name ends in .tmp, so it's never synced.
func temporaryFolder(for target: URL) throws -> URL {
    let folder = target.deletingLastPathComponent().appendingPathComponent(".cryptsync-\(UUID().uuidString).tmp")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return folder
}

/// Replaces a file in one step and keeps its permissions.
func swapFile(_ target: URL, for new: URL) throws {
    var info = stat()
    if stat(target.path, &info) == 0 { chmod(new.path, info.st_mode & 0o7777) }
    guard rename(new.path, target.path) == 0 else { throw SyncError("couldn't be replaced") }
}

#else

func moveToTrash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

/// A folder on the same drive as `target`.
func temporaryFolder(for target: URL) throws -> URL {
    try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
}

/// Replaces a file in one step and keeps its permissions.
func swapFile(_ target: URL, for new: URL) throws { _ = try FileManager.default.replaceItemAt(target, withItemAt: new) }

#endif
