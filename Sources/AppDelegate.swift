import Cocoa
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    var entryWindow: NSWindow?
    var lockedController: LockedWindowController?

    let pomodoro = PomodoroState()
    private var currentConfig: LockConfig?
    private var pomodoroActive = false
    private var breakTimer: Timer?
    private var breakCountdownWindow: NSPanel?
    private var visibilityObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        showEntry()
        observeEntryWindowVisibility()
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
            action: #selector(showAbout(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())
        // Safe to expose unconditionally: applicationShouldTerminate refuses
        // while a lock is active, so this only works between sessions.
        appMenu.addItem(NSMenuItem(
            title: "Quit Lock In",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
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

    @objc func showAbout(_ sender: Any?) {
        let body = """
        Lock In opens one website in a full-screen window and keeps you there \
        for a set time. Optionally it alternates focus blocks with breaks.

        How the lock works

        The session window is borderless and sits above every other app's \
        window, on every Space. App switching, the Dock, the menu bar, the \
        Apple menu, Cmd-Q and the Force Quit dialog are all disabled while a \
        session runs. Other apps can still launch, but their windows open \
        behind the lock window, so they're invisible and unclickable — \
        including Activity Monitor. Additional monitors are blacked out.

        Navigation is restricted to the domain you chose and its subdomains. \
        Sign-in providers are always permitted, otherwise login flows would \
        dead-end mid-redirect. Iframes and embedded widgets load freely so \
        captchas and OAuth popups work.

        How you get out

        A single session ends when the timer does; you then choose to continue \
        in free-flow or finish. In pomodoro mode focus and break alternate, and \
        you can end the cycle from the break screen or the floating countdown.

        Before then, there is no in-app exit. This is deliberate. It is not, \
        however, unbreakable: the process runs as you, so a force shutdown \
        (hold the power button), an SSH session from another machine, or \
        booting to Recovery will all end it. There is no privileged helper or \
        system extension involved. The lock is strong enough that quitting has \
        to be a decision rather than an impulse — not strong enough to survive \
        someone genuinely determined.

        Requires macOS 13 or later on Apple Silicon.
        """

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.paragraphSpacing = 8

        let credits = NSAttributedString(
            string: body,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .paragraphStyle: paragraph,
                .foregroundColor: NSColor.labelColor,
            ]
        )

        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            .applicationVersion: "build \(EntryView.buildStamp)",
        ])
        NSApp.activate(ignoringOtherApps: true)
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
        let view = EntryView(
            pomodoro: pomodoro,
            onStart: { [weak self] config in self?.startLock(config: config) },
            onStopPomodoro: { [weak self] in self?.stopPomodoro() },
            onSkipBreak: { [weak self] in self?.endBreak() }
        )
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
        currentConfig = config
        if config.breakDuration != nil { pomodoroActive = true }
        hideBreakCountdown()
        pomodoro.isOnBreak = false
        pomodoro.breakEndTime = nil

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

        // In pomodoro mode a finished focus block rolls straight into a break.
        if pomodoroActive, let config = currentConfig, let seconds = config.breakDuration {
            pomodoro.completedFocusBlocks += 1
            pomodoro.totalFocusSeconds += config.duration
            beginBreak(seconds: seconds)
        }
    }

    // MARK: - Pomodoro

    private func beginBreak(seconds: TimeInterval) {
        pomodoro.isOnBreak = true
        pomodoro.breakEndTime = Date().addingTimeInterval(seconds)
        updateBreakCountdownVisibility()

        breakTimer?.invalidate()
        breakTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, let end = self.pomodoro.breakEndTime else { return }
            if Date() >= end { self.endBreak() }
        }
    }

    /// Ends the break early or on time and re-locks for the next focus block.
    func endBreak() {
        breakTimer?.invalidate(); breakTimer = nil
        hideBreakCountdown()
        pomodoro.isOnBreak = false
        pomodoro.breakEndTime = nil
        guard pomodoroActive, let config = currentConfig else { return }
        startLock(config: config)
    }

    /// Leaves pomodoro mode entirely and returns to the setup screen. Reachable
    /// from the break screen and from the floating countdown, so a finished
    /// session never needs the timer to be waited out.
    func stopPomodoro() {
        breakTimer?.invalidate(); breakTimer = nil
        hideBreakCountdown()
        pomodoroActive = false
        pomodoro.isOnBreak = false
        pomodoro.breakEndTime = nil
        pomodoro.completedFocusBlocks = 0
        pomodoro.totalFocusSeconds = 0
        currentConfig = nil

        // Surface the setup screen so it's obvious the cycle has stopped.
        if let win = entryWindow {
            win.makeKeyAndOrderFront(nil)
        } else {
            showEntry()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The floating countdown exists only to cover the case where the break
    /// screen isn't on screen. Showing both at once is redundant, so the panel
    /// tracks whether the entry window is actually visible (not hidden behind
    /// another app, not minimised).
    private func updateBreakCountdownVisibility() {
        guard pomodoro.isOnBreak else {
            hideBreakCountdown()
            return
        }
        let entryOnScreen = entryWindow.map {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        } ?? false
        if entryOnScreen {
            hideBreakCountdown()
        } else {
            showBreakCountdown()
        }
    }

    private func observeEntryWindowVisibility() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateBreakCountdownVisibility()
            }
            visibilityObservers.append(token)
        }
    }

    /// A small always-on-top countdown so the break remains visible while
    /// working in other apps — the entry window is easily buried otherwise.
    private func showBreakCountdown() {
        guard breakCountdownWindow == nil else { return }
        let view = BreakCountdownView(
            pomodoro: pomodoro,
            onSkip: { [weak self] in self?.endBreak() },
            onStop: { [weak self] in self?.stopPomodoro() }
        )
        let hosting = NSHostingController(rootView: view)
        // .nonactivatingPanel keeps focus in whatever app you're using.
        let panel = NSPanel(contentViewController: hosting)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.setContentSize(NSSize(width: 210, height: 96))
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(
                x: screen.frame.maxX - 210 - 24,
                y: screen.frame.maxY - 96 - 24
            ))
        }
        panel.setFrameAutosaveName("LockInBreakCountdown")
        panel.orderFrontRegardless()
        breakCountdownWindow = panel
    }

    private func hideBreakCountdown() {
        breakCountdownWindow?.orderOut(nil)
        breakCountdownWindow = nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Block Cmd-Q and any in-app quit attempts while locked.
        return lockedController == nil ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return lockedController == nil
    }
}
