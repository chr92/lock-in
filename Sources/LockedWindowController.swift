import Cocoa
import WebKit
import SwiftUI

// Borderless NSWindows refuse to become key by default, which is why text
// input was producing NSBeep — keystrokes had nowhere to go. Override here.
final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class LockSessionState: ObservableObject {
    let startTime: Date
    let endTime: Date
    let totalDuration: TimeInterval
    @Published var isFreeflow: Bool = false

    init(startTime: Date, endTime: Date, totalDuration: TimeInterval) {
        self.startTime = startTime
        self.endTime = endTime
        self.totalDuration = totalDuration
    }
}

final class LockedWindowController: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let config: LockConfig
    private let onComplete: () -> Void
    private let state: LockSessionState

    private var window: NSWindow!
    private var webView: WKWebView!
    private var overlayWindow: NSWindow!
    private var keyMonitor: Any?
    private var timer: Timer?
    private var savedPresentationOptions: NSApplication.PresentationOptions
    private var timeUpHandled = false
    private var blackoutWindows: [NSWindow] = []
    private var primaryScreen: NSScreen?
    private var screenObserver: NSObjectProtocol?

    init(config: LockConfig, onComplete: @escaping () -> Void) {
        self.config = config
        let now = Date()
        self.state = LockSessionState(
            startTime: now,
            endTime: now.addingTimeInterval(config.duration),
            totalDuration: config.duration
        )
        self.onComplete = onComplete
        self.savedPresentationOptions = NSApp.presentationOptions
        super.init()
    }

    func show() {
        primaryScreen = NSScreen.main ?? NSScreen.screens.first!
        let frame = primaryScreen!.frame

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true

        webView = WKWebView(frame: frame, configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = config.userAgent

        window = KeyableWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = webView
        window.isMovable = false
        window.isReleasedWhenClosed = false
        // .floating (not .screenSaver) so 1Password's quick-access panel and
        // similar OS-level helpers can render above us. Cmd-Tab and the Dock
        // are still blocked via presentation options below.
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)

        // Load AFTER the window is on-screen so WKWebView has a known backing
        // scale factor when canvas-heavy pages (Google Docs) initialize their
        // renderer. Loading before makeKeyAndOrderFront made Docs blurry on
        // retina because window.devicePixelRatio started at 1× and the canvas
        // never re-sampled to 2×.
        webView.load(URLRequest(url: config.initialURL))

        installOverlay(parentFrame: frame)
        installKioskMode()
        installKeyMonitor()
        configureBlackouts()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.configureBlackouts()
        }
        startTimer()

        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Reload / zoom (called from AppDelegate menu items)

    func reload() { webView.reload() }
    func zoom(by factor: CGFloat) { webView.pageZoom *= factor }
    func resetZoom() { webView.pageZoom = 1.0 }
    func resetToStart() { webView.load(URLRequest(url: config.initialURL)) }

    // MARK: - Multi-monitor blackout

    private func configureBlackouts() {
        let screens = NSScreen.screens
        // If primary got unplugged, fall back.
        if let p = primaryScreen, !screens.contains(p) {
            primaryScreen = NSScreen.main ?? screens.first
        }
        guard let primary = primaryScreen else { return }

        // Move the lock window to whichever screen is primary.
        window.setFrame(primary.frame, display: true)

        // Tear down existing blackouts and rebuild for current screens.
        for w in blackoutWindows { w.orderOut(nil) }
        blackoutWindows.removeAll()
        for screen in screens where screen != primary {
            let win = makeBlackoutWindow(for: screen)
            win.orderFrontRegardless()
            blackoutWindows.append(win)
        }
    }

    private func makeBlackoutWindow(for screen: NSScreen) -> NSWindow {
        let view = BlackoutView { [weak self] in
            self?.primaryScreen = screen
            self?.configureBlackouts()
        }
        let host = NSHostingController(rootView: view)
        let win = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.contentViewController = host
        win.backgroundColor = .black
        win.isOpaque = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        win.isMovable = false
        win.isReleasedWhenClosed = false
        win.setFrame(screen.frame, display: false)
        return win
    }

    private func installOverlay(parentFrame: NSRect) {
        let view = TimerOverlay(
            state: state,
            primaryHost: config.initialURL.host ?? "",
            intention: config.intention,
            onEndSession: { [weak self] in self?.onComplete() },
            onReset: { [weak self] in self?.resetToStart() }
        )
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.styleMask = [.borderless]
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = false
        win.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        win.ignoresMouseEvents = false
        win.isMovableByWindowBackground = true
        win.setContentSize(NSSize(width: 44, height: 44))
        win.setFrameOrigin(NSPoint(
            x: parentFrame.maxX - 44 - 24,
            y: parentFrame.maxY - 44 - 24
        ))
        win.setFrameAutosaveName("LockInOverlay")  // remember user's drag position
        win.orderFrontRegardless()
        overlayWindow = win
    }

    private func installKioskMode() {
        NSApp.presentationOptions = [
            .hideDock,
            .hideMenuBar,
            .disableAppleMenu,
            .disableProcessSwitching,
            .disableForceQuit,
            .disableHideApplication,
        ]
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods.contains(.command) {
                let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
                if ["q", "w", "h", "m", "`"].contains(chars) {
                    return nil
                }
                // Swallow Cmd-Space (Spotlight) but only when no other modifiers
                // are held — preserves Cmd-Shift-Space (1Password default).
                // Note: Spotlight is a system hotkey so this is best-effort; if
                // it still leaks, disable Spotlight in System Settings → Keyboard.
                if mods == .command && chars == " " {
                    return nil
                }
            }
            return event
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.timeUpHandled, !self.state.isFreeflow else { return }
            if Date() >= self.state.endTime {
                self.timeUpHandled = true
                self.timer?.invalidate()
                self.presentTimeUp()
            }
        }
    }

    private func presentTimeUp() {
        // Pomodoro gets a heads-up too, so work can be saved before the lock
        // drops — but no option to extend, since that would defeat the cycle.
        // The break clock only starts once this is dismissed, so time spent
        // saving isn't taken out of the break.
        if config.breakDuration != nil {
            let alert = NSAlert()
            alert.messageText = "Time for a break"
            alert.informativeText = "Focus block finished. Save anything you need to — your break starts when you continue."
            alert.addButton(withTitle: "Start break")
            alert.alertStyle = .informational
            alert.beginSheetModal(for: window) { [weak self] _ in
                self?.onComplete()
            }
            return
        }

        let alert = NSAlert()
        alert.messageText = "Time's up"
        alert.informativeText = "Keep going in free-flow mode (no countdown), or end the session now?"
        alert.addButton(withTitle: "Keep going")
        alert.addButton(withTitle: "End session")
        alert.alertStyle = .informational

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return }
            if response == .alertFirstButtonReturn {
                self.enterFreeflow()
            } else {
                self.onComplete()
            }
        }
    }

    private func enterFreeflow() {
        state.isFreeflow = true
        // No more countdown checks needed; the SwiftUI Timer.publish in the
        // overlay drives the count-up display from state.startTime.
        timer?.invalidate()
        timer = nil
    }

    func tearDown() {
        timer?.invalidate(); timer = nil
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let o = screenObserver { NotificationCenter.default.removeObserver(o); screenObserver = nil }
        NSApp.presentationOptions = savedPresentationOptions
        overlayWindow?.orderOut(nil)
        for w in blackoutWindows { w.orderOut(nil) }
        blackoutWindows.removeAll()
        window?.orderOut(nil)
    }

    // MARK: Domain enforcement

    private func isAllowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        for allowed in config.allowedHosts {
            if host == allowed || host.hasSuffix("." + allowed) { return true }
        }
        return false
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel); return
        }
        if let scheme = url.scheme?.lowercased(), scheme == "about" || scheme == "data" {
            decisionHandler(.allow); return
        }
        // Only enforce the allowlist on top-level navigations. Iframes and
        // embedded widgets (reCAPTCHA, OAuth flows, Stripe checkout, etc.)
        // need to load from third-party domains to function. The user still
        // can't navigate AWAY from the allowed domain — top-level link clicks
        // and target=_blank popups go through this policy / createWebViewWith.
        if let target = navigationAction.targetFrame, !target.isMainFrame {
            decisionHandler(.allow); return
        }
        decisionHandler(isAllowed(url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, isAllowed(url) {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    // Deny all camera/microphone requests. Without this handler, pages that
    // probe getUserMedia can trigger macOS's orange mic indicator even before
    // a user prompt resolves.
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

// MARK: - Timer overlay

struct TimerOverlay: View {
    @ObservedObject var state: LockSessionState
    let primaryHost: String
    let intention: String
    let onEndSession: () -> Void
    let onReset: () -> Void
    @State private var displayTime: TimeInterval = 0
    @State private var isVisible: Bool = false
    @State private var pendingDismiss: DispatchWorkItem?

    private var progress: Double {
        if state.isFreeflow { return 1.0 }
        guard state.totalDuration > 0 else { return 0 }
        return max(0, min(1, displayTime / state.totalDuration))
    }

    private var ringColor: Color {
        state.isFreeflow ? Color.green.opacity(isVisible ? 1.0 : 0.9)
                         : Color.white.opacity(isVisible ? 1.0 : 0.85)
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.65))
            Circle()
                .stroke(Color.white.opacity(0.15), lineWidth: 2.5)
                .padding(6)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(ringColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(6)
                .animation(.linear(duration: 0.5), value: progress)
        }
        .frame(width: 36, height: 36)
        .padding(4)
        .contentShape(Circle())
        .onHover { setHover($0) }
        .popover(isPresented: $isVisible, arrowEdge: .top) {
            popoverContent
                .onHover { setHover($0) }
        }
        .onAppear { tick() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in tick() }
    }

    @ViewBuilder
    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.isFreeflow {
                Text("FREE FLOW")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(2)
                    .foregroundColor(.green)
            }
            Text(format(displayTime))
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
            if !intention.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text("FOCUS")
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(1.5)
                        .foregroundColor(.secondary)
                    Text(intention)
                        .font(.callout)
                        .fontWeight(.medium)
                        // Wrap rather than widen; cap the height so a pasted
                        // paragraph can't turn the popover into a wall of text.
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("Locked to \(primaryHost)")
                .font(.caption)
                .foregroundColor(.secondary)
            Divider()
            Button(action: onReset) {
                Text("Return to original URL").frame(maxWidth: .infinity)
            }
            if state.isFreeflow {
                Button(action: onEndSession) {
                    Text("End session").frame(maxWidth: .infinity)
                }
            } else {
                Text("Drag to move")
                    .font(.caption2)
                    .foregroundColor(.secondary.opacity(0.7))
            }
        }
        .padding(14)
        // A fixed width is what forces long intention text to wrap; with only a
        // minimum, the popover would stretch to fit the longest line instead.
        .frame(width: 250, alignment: .leading)
    }

    // Show on hover-in immediately; on hover-out, schedule a short delayed
    // dismiss so the cursor has time to cross from the ring into the popover
    // (or back). Re-hovering either surface cancels the pending dismissal.
    private func setHover(_ entering: Bool) {
        pendingDismiss?.cancel()
        pendingDismiss = nil
        if entering {
            isVisible = true
        } else {
            let work = DispatchWorkItem { isVisible = false }
            pendingDismiss = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }

    private func tick() {
        if state.isFreeflow {
            displayTime = max(0, Date().timeIntervalSince(state.startTime))
        } else {
            displayTime = max(0, state.endTime.timeIntervalSinceNow)
        }
    }

    private func format(_ t: TimeInterval) -> String {
        let total = Int(t)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Floating break countdown

/// Stays on top across Spaces during a pomodoro break so the remaining time is
/// visible while working in other apps.
struct BreakCountdownView: View {
    @ObservedObject var pomodoro: PomodoroState
    let onSkip: () -> Void
    let onStop: () -> Void
    @State private var isHovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let remaining = max(0, pomodoro.breakEndTime?.timeIntervalSinceNow ?? 0)
            VStack(spacing: 2) {
                Text("BREAK")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(2)
                    .foregroundColor(.white.opacity(0.6))
                Text(format(remaining))
                    .font(.system(size: 30, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.white)
                if isHovering {
                    // Both escape hatches live here so ending a pomodoro never
                    // requires digging the setup window out from behind others.
                    HStack(spacing: 10) {
                        Button(action: onSkip) {
                            Text("Focus now").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.white.opacity(0.85))

                        Text("·").font(.caption2).foregroundColor(.white.opacity(0.35))

                        Button(action: onStop) {
                            Text("End pomodoro").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.orange.opacity(0.95))
                    }
                } else {
                    Text(remaining <= 60 ? "starting soon" : "hover for options")
                        .font(.caption2)
                        .foregroundColor(
                            remaining <= 60 ? .orange : .white.opacity(0.45)
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.black.opacity(0.78))
            )
        }
        .onHover { isHovering = $0 }
    }

    private func format(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Blackout overlay for non-primary monitors

struct BlackoutView: View {
    let onMoveHere: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                VStack(spacing: 14) {
                    Text("This screen is locked")
                        .font(.title3)
                        .foregroundColor(.white.opacity(0.45))
                    Button(action: onMoveHere) {
                        Text("Move lock-in here")
                            .padding(.horizontal, 20)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                .position(x: geo.size.width / 2, y: geo.size.height * 0.75)
            }
            .ignoresSafeArea()
        }
    }
}
