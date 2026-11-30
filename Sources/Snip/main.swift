import AppKit
import ServiceManagement

// Snip lives in the menu bar (scissors icon). ⌥⇧⌘4 from anywhere captures a
// region and opens the markup editor.
//   Snip --selftest out.png   renders a sample with every mark type, then exits

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--selftest" { exit(MainActor.assumeIsolated { SnipSelfTest.run(args[2]) }) }

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var status: NSStatusItem?
    private var loginItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        SnipHotKey.register()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A stable name lets macOS and menu bar managers (Ice, Bartender) identify
        // the item and remember where it was placed.
        item.autosaveName = "snipIcon"
        item.behavior = []  // never let ⌘-dragging it off the bar remove it
        item.isVisible = true
        item.button?.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Snip")
        item.button?.toolTip = "Snip (\(SnipHotKey.label))"
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(action("Capture Region", #selector(capture), key: "4", mods: [.command, .option, .shift]))
        menu.addItem(action("Annotate Clipboard Image", #selector(clipboard)))
        menu.addItem(action("Open Image…", #selector(openImage)))
        menu.addItem(.separator())
        let login = action("Open at Login", #selector(toggleLogin))
        loginItem = login
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(action("Quit Snip", #selector(quit), key: "q", mods: .command))
        item.menu = menu
        status = item
    }

    /// Clicking the Dock icon (shown while an editor is open) with nothing open starts a capture.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { Snip.capture() } }
        return true
    }

    /// `open -a Snip shot.png`, dropping images on the Dock icon, or the URL scheme:
    /// snip://capture · snip://clipboard (for Raycast, Shortcuts, Alfred …).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls {
                if url.scheme == "snip" {
                    switch url.host {
                    case "clipboard": Snip.fromClipboard()
                    default: Snip.capture()
                    }
                } else if let img = NSImage(contentsOf: url) {
                    Snip.edit(img)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func action(_ title: String, _ sel: Selector, key: String = "", mods: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        return i
    }

    // Let the menu close before the region picker takes over the screen.
    @objc private func capture() { DispatchQueue.main.async { MainActor.assumeIsolated { Snip.capture() } } }
    @objc private func clipboard() { MainActor.assumeIsolated { Snip.fromClipboard() } }
    @objc private func openImage() { MainActor.assumeIsolated { Snip.openImage() } }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert(error: error)
            a.informativeText = "Open at Login works when Snip runs from Snip.app (scripts/build-app.sh --install)."
            a.runModal()
        }
    }

    /// Hidden while Snip is a menu bar app, but its key equivalents still drive
    /// copy/paste/undo in the editor's text field.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Snip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
