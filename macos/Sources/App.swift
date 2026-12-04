import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = Model()
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var changes: AnyCancellable?
    private let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Open CryptSync Local", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Sync Now", action: #selector(sync), keyEquivalent: "").target = self
        pause.target = self
        menu.addItem(pause)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        NSApp.mainMenu = mainMenu()
        changes = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateIcon() }
        updateIcon()
        if model.pairs.isEmpty { show() }
    }

    private func updateIcon() {
        let (name, text) = model.hasProblem ? ("exclamationmark.lock", "Some files aren't synced") : model.paused ? ("lock.slash", "Paused")
            : model.busy ? ("lock.rotation", "Syncing") : ("lock.doc", "Up to date")
        item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "CryptSync Local: \(text)")
        item.button?.toolTip = text
    }

    /// Gives the window its usual shortcuts, such as paste and close.
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        add("CryptSync Local", [("Quit CryptSync Local", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }

    func menuNeedsUpdate(_ menu: NSMenu) { pause.title = model.paused ? "Resume" : "Pause" }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return true }
    @objc private func togglePause() { model.paused.toggle() }
    @objc private func sync() { model.syncAll() }

    @objc private func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainView(model: model)))
            w.title = "CryptSync Local"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
