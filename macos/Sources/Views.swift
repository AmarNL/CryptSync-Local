import AppKit
import SwiftUI

/// Local view state. `@State` needs a compiler plugin that only ships with full Xcode.
final class Local<T>: ObservableObject {
    @Published var value: T
    init(_ value: T) { self.value = value }
}

struct MainView: View {
    @ObservedObject var model: Model
    @StateObject private var editing = Local<Pair?>(nil)

    var body: some View {
        TabView {
            folders.tabItem { Text("Folders") }
            activity.tabItem { Text("Activity") }
            about.tabItem { Text("About") }
        }
        .padding(16)
        .frame(width: 680, height: 460)
        .sheet(item: $editing.value) { pair in EditView(model: model, pair: pair) { editing.value = nil } }
    }

    private var folders: some View {
        VStack(spacing: 12) {
            if model.pairs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "lock.doc").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("No folders yet").font(.headline)
                    Text("Choose a folder you work in and a folder for its encrypted copy, such as one in your cloud storage.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.pairs) { PairRow(model: model, pair: $0) { editing.value = $0 } }
            }
            HStack {
                Button("Add Folder…") { editing.value = Pair() }
                Toggle("Open at login", isOn: $model.opensAtLogin)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button(model.paused ? "Resume" : "Pause") { model.paused.toggle() }
                Button("Sync Now") { model.syncAll() }.disabled(model.paused || model.busy || model.pairs.isEmpty)
            }
        }
        .padding(12)
    }

    private var activity: some View {
        List(Array(model.activity.enumerated()), id: \.offset) { Text($0.element).textSelection(.enabled) }
            .overlay { if model.activity.isEmpty { Text("Nothing has been synced since the app was opened.").foregroundStyle(.secondary) } }
            .padding(12)
    }

    private var about: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            Text("CryptSync Local").font(.title2.bold())
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") for Mac, by Amar Rassam")
            Text("Based on CryptSync by Stefan Küng, and 7-Zip by Igor Pavlov.\nFree software under the GPL-3.0 license.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Link("This project", destination: URL(string: "https://github.com/AmarNL/CryptSync-Local")!)
                Link("The original CryptSync", destination: URL(string: "https://github.com/stefankueng/CryptSync")!)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PairRow: View {
    @ObservedObject var model: Model
    let pair: Pair
    let edit: (Pair) -> Void

    var body: some View {
        let status = model.status[pair.id] ?? .init()
        HStack {
            Toggle("Sync this folder", isOn: Binding(get: { pair.enabled }, set: { model.setEnabled($0, pair) })).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { folder(pair.plain); Image(systemName: arrow).foregroundStyle(.secondary); folder(pair.encrypted) }
                Text(!pair.enabled ? "Off" : model.paused ? "Paused" : status.text).font(.callout)
                    .foregroundStyle(pair.enabled && status.isProblem ? .orange : .secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if status.canForce { Button("Review…") { model.forceSync(pair) } }
            Button("Edit…") { edit(pair) }
            Button("Remove…") { model.remove(pair) }
        }
        .padding(.vertical, 4)
    }

    private var arrow: String { pair.direction == .both ? "arrow.left.arrow.right" : pair.direction == .toEncrypted ? "arrow.right" : "arrow.left" }
    private func folder(_ path: String) -> some View {
        Button((path as NSString).lastPathComponent) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }.buttonStyle(.link).help(path)
    }
}

struct EditView: View {
    @ObservedObject var model: Model
    @StateObject private var pair: Local<Pair>
    @StateObject private var password: Local<String>
    @StateObject private var problem = Local<String?>(nil)
    @StateObject private var checking = Local(false)
    private let isNew: Bool, close: () -> Void

    init(model: Model, pair: Pair, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        isNew = !model.pairs.contains { $0.id == pair.id }
        _pair = StateObject(wrappedValue: Local(pair))
        _password = StateObject(wrappedValue: Local(Keychain.password(pair.id) ?? ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                folder("Your folder", $pair.value.plain)
                folder("Encrypted folder", $pair.value.encrypted)
                SecureField("Password", text: $password.value)
                Picker("Sync", selection: $pair.value.direction) {
                    Text("Both ways").tag(Direction.both)
                    Text("Only to the encrypted folder").tag(Direction.toEncrypted)
                    Text("Only to your folder").tag(Direction.toPlain)
                }
                Toggle("When a file is deleted, also move its copy to the Trash", isOn: $pair.value.syncDeletions)
                Picker("File names", selection: $pair.value.names) {
                    Text("Hidden").tag(Names.Style.hidden)
                    Text("Hidden, short").tag(Names.Style.hiddenShort)
                    Text("Visible").tag(Names.Style.visible)
                }
                Picker("File type", selection: $pair.value.fileExtension) { Text(".cryptsync").tag("cryptsync"); Text(".7z").tag("7z") }
                TextField("Skip", text: $pair.value.ignore, prompt: Text("*.log|build"))
                TextField("Don't encrypt", text: $pair.value.copyOnly, prompt: Text("*.public"))
            }
            Text("Without the password nobody can open the encrypted files, including you. If you also use CryptSync on Windows, choose the same password, file names and file type there.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = problem.value { Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                if checking.value { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save", action: save).keyboardShortcut(.defaultAction).disabled(checking.value)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func folder(_ title: String, _ path: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack {
                Text(path.wrappedValue.isEmpty ? "None" : (path.wrappedValue as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(path.wrappedValue.isEmpty ? .secondary : .primary)
                Spacer()
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
                    if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
                }
                .accessibilityLabel("Choose \(title.lowercased())")
            }
        }
    }

    private func save() {
        checking.value = true
        problem.value = nil
        model.save(pair.value, password: password.value) { message in
            checking.value = false
            problem.value = message
            if message == nil { close() }
        }
    }
}
