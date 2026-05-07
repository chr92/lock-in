import Cocoa
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    var entryWindow: NSWindow?
    var lockedController: LockedWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        showEntry()
    }

    // The menu bar is hidden once the lock starts, but macOS still routes
    // Cmd-key shortcuts through NSApp.mainMenu — without an Edit menu installed,
    // Cmd-C/V/X/A/Z all NSBeep. Selectors are dispatched up the responder chain
    // and handled by WKWebView when it's the first responder.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(
            title: "About Lock In",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(aboutItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(editMenuItem(title: "Undo", selector: "undo:", key: "z"))
        let redo = editMenuItem(title: "Redo", selector: "redo:", key: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(editMenuItem(title: "Cut", selector: "cut:", key: "x"))
        edit.addItem(editMenuItem(title: "Copy", selector: "copy:", key: "c"))
        edit.addItem(editMenuItem(title: "Paste", selector: "paste:", key: "v"))
        edit.addItem(editMenuItem(title: "Select All", selector: "selectAll:", key: "a"))
        editItem.submenu = edit
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let view = NSMenu(title: "View")
        let reloadItem = NSMenuItem(title: "Reload", action: #selector(reloadPage(_:)), keyEquivalent: "r")
        reloadItem.target = self
        view.addItem(reloadItem)
        view.addItem(.separator())
        let zoomInItem = NSMenuItem(title: "Zoom In", action: #selector(zoomIn(_:)), keyEquivalent: "+")
        zoomInItem.target = self
        view.addItem(zoomInItem)
        let zoomOutItem = NSMenuItem(title: "Zoom Out", action: #selector(zoomOut(_:)), keyEquivalent: "-")
        zoomOutItem.target = self
        view.addItem(zoomOutItem)
        let actualSizeItem = NSMenuItem(title: "Actual Size", action: #selector(resetZoom(_:)), keyEquivalent: "0")
        actualSizeItem.target = self
        view.addItem(actualSizeItem)
        viewItem.submenu = view
        mainMenu.addItem(viewItem)

        NSApp.mainMenu = mainMenu
    }

    @objc func reloadPage(_ sender: Any?) { lockedController?.reload() }
    @objc func zoomIn(_ sender: Any?)     { lockedController?.zoom(by: 1.1) }
    @objc func zoomOut(_ sender: Any?)    { lockedController?.zoom(by: 1.0 / 1.1) }
    @objc func resetZoom(_ sender: Any?)  { lockedController?.resetZoom() }

    // Edit-menu actions live on NSResponder/NSText and are dispatched up the
    // responder chain (handled by WKWebView). They can't be expressed as
    // #selector since the receiver class is unknown here, so we wrap the
    // string-form Selector in one place.
    private func editMenuItem(title: String, selector: String, key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: Selector((selector)), keyEquivalent: key)
    }

    func showEntry() {
        let view = EntryView { config in
            self.startLock(config: config)
        }
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Lock In"
        window.styleMask = [.titled, .closable, .miniaturizable]
        // Window content size auto-fits the SwiftUI .frame(...) declared in EntryView.
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        entryWindow = window
    }

    func startLock(config: LockConfig) {
        entryWindow?.orderOut(nil)
        let controller = LockedWindowController(config: config) { [weak self] in
            self?.endLock()
        }
        controller.show()
        lockedController = controller
    }

    func endLock() {
        // Bring the entry window back up before tearing down lock windows so
        // we never have zero windows visible (which would terminate the app).
        if let win = entryWindow {
            win.makeKeyAndOrderFront(nil)
        } else {
            showEntry()
        }
        NSApp.activate(ignoringOtherApps: true)
        lockedController?.tearDown()
        lockedController = nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Block Cmd-Q and any in-app quit attempts while locked.
        return lockedController == nil ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return lockedController == nil
    }
}
