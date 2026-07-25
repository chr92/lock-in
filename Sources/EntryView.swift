import SwiftUI

// The user agent materially changes how sites behave, and a *stale* one is
// actively harmful — claiming Safari 18.3 made Google Docs take a legacy code
// path that rasterized the document canvas at half size (verified: 452x168
// backing for 904x336 css), producing blurry text. Claiming Chrome makes
// 750words.com return 403. So the default reports Safari at whatever version
// is actually installed on this machine, which stays correct over time.
enum BrowserIdentity {
    /// Version of Safari installed on this machine, e.g. "26.5".
    static var installedSafariVersion: String? {
        guard let info = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist"),
              let version = info["CFBundleShortVersionString"] as? String,
              !version.isEmpty
        else { return nil }
        return version
    }

    /// nil means leave WKWebView's own user agent alone.
    ///
    /// Never hardcode a version — a stale one silently degrades sites, and
    /// Chrome is not a safe substitute (750words.com answers it with a 403).
    /// If Safari can't be found, fall back to the stock agent rather than
    /// guessing a version number.
    static var userAgent: String? {
        guard let version = installedSafariVersion else { return nil }
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
             + "(KHTML, like Gecko) Version/\(version) Safari/605.1.15"
    }
}

enum SessionMode: String, CaseIterable, Identifiable {
    case single = "Single session"
    case pomodoro = "Pomodoro"
    var id: String { rawValue }
}

struct LockConfig {
    let initialURL: URL
    let allowedHosts: Set<String>
    let duration: TimeInterval
    let userAgent: String?
    /// Optional note shown in the timer popover during a session.
    let intention: String
    /// Non-nil puts the session in pomodoro mode: when the focus timer ends the
    /// lock releases for this long, then re-locks automatically.
    let breakDuration: TimeInterval?
}

/// Drives the break screen. Owned by AppDelegate so it survives the lock
/// window being torn down and rebuilt between focus blocks.
final class PomodoroState: ObservableObject {
    @Published var isOnBreak: Bool = false
    @Published var breakEndTime: Date?
    @Published var completedFocusBlocks: Int = 0
    @Published var totalFocusSeconds: TimeInterval = 0
}

/// Large hh:mm duration control. Each column has its own arrows that move by a
/// single unit, and each column can be typed into directly. Steps are applied
/// to the total, so nudging minutes past 59 rolls the hour over naturally.
struct DurationField: View {
    let label: String
    @Binding var minutes: Int
    let range: ClosedRange<Int>

    var body: some View {
        VStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .tracking(2)
                .foregroundColor(.secondary)

            HStack(alignment: .center, spacing: 4) {
                ComponentStepper(
                    value: minutes / 60,
                    canIncrease: minutes + 60 <= range.upperBound,
                    canDecrease: minutes - 60 >= range.lowerBound,
                    onStep: { apply(delta: $0 * 60) },
                    onType: { typed in setTotal(typed * 60 + minutes % 60) }
                )

                Text(":")
                    .font(.system(size: 40, weight: .semibold, design: .monospaced))
                    .padding(.bottom, 2)

                ComponentStepper(
                    value: minutes % 60,
                    canIncrease: minutes + 1 <= range.upperBound,
                    canDecrease: minutes - 1 >= range.lowerBound,
                    onStep: { apply(delta: $0) },
                    onType: { typed in setTotal((minutes / 60) * 60 + typed) }
                )
            }
        }
    }

    private func apply(delta: Int) { setTotal(minutes + delta) }

    private func setTotal(_ total: Int) {
        minutes = min(range.upperBound, max(range.lowerBound, total))
    }
}

/// One two-digit column with an arrow above and below, each moving by 1.
private struct ComponentStepper: View {
    let value: Int
    let canIncrease: Bool
    let canDecrease: Bool
    let onStep: (Int) -> Void
    let onType: (Int) -> Void

    @State private var text: String = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(spacing: 1) {
            arrow("chevron.up", enabled: canIncrease) { onStep(1) }

            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 40, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .frame(width: 66)
                .focused($isEditing)
                .onSubmit { commit() }

            arrow("chevron.down", enabled: canDecrease) { onStep(-1) }
        }
        .onAppear { text = String(format: "%02d", value) }
        // Don't fight the user mid-edit; resync only when the field is idle.
        .onChange(of: value) { newValue in
            if !isEditing { text = String(format: "%02d", newValue) }
        }
        .onChange(of: isEditing) { editing in
            if !editing { commit() }
        }
    }

    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(enabled ? .accentColor : .secondary.opacity(0.3))
                .frame(width: 66, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func commit() {
        let raw = text.trimmingCharacters(in: .whitespaces)
        if let typed = Int(raw) {
            onType(max(0, typed))
        }
        text = String(format: "%02d", value)
    }
}

struct EntryView: View {
    @ObservedObject var pomodoro: PomodoroState

    @State private var urlString: String = ""
    @State private var intention: String = ""
    // Each mode keeps its own length, so switching tabs doesn't clobber the
    // other's value: 10 for a one-off, the classic 25/5 for pomodoro.
    @State private var minutes: Int = 10
    @State private var focusMinutes: Int = 25
    @State private var breakMinutes: Int = 5
    @State private var mode: SessionMode = .single
    @State private var validationError: String?

    let onStart: (LockConfig) -> Void
    let onStopPomodoro: () -> Void
    let onSkipBreak: () -> Void

    private let authProviderHosts: [String] = [
        "accounts.google.com",
        "appleid.apple.com",
        "login.microsoftonline.com",
        "login.live.com",
    ]

    var body: some View {
        Group {
            if pomodoro.isOnBreak {
                breakView
            } else {
                setupView
            }
        }
        .padding(20)
        .frame(width: 460, height: 640)
    }

    // MARK: - Break screen

    private var breakView: some View {
        VStack(spacing: 16) {
            Spacer()

            Text("Break")
                .font(.system(size: 28, weight: .bold))

            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(format(max(0, pomodoro.breakEndTime?.timeIntervalSinceNow ?? 0)))
                    .font(.system(size: 56, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
            }

            if let end = pomodoro.breakEndTime {
                Text("Focus resumes at \(end.formatted(date: .omitted, time: .shortened))")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }

            if pomodoro.completedFocusBlocks > 0 {
                Text("\(pomodoro.completedFocusBlocks) focus block\(pomodoro.completedFocusBlocks == 1 ? "" : "s") done · \(humanDuration(pomodoro.totalFocusSeconds)) of focus")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button(action: onSkipBreak) {
                Text("Start focus now").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)

            Button(action: onStopPomodoro) {
                Text("Stop pomodoro").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .controlSize(.large)

            Text("You can quit the app entirely with Cmd-Q during a break.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Setup screen

    private var setupView: some View {
        VStack(spacing: 14) {
            Text("Lock In")
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 4)

            TextField("allowed domain", text: $urlString)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15, design: .monospaced))
                .multilineTextAlignment(.center)

            TextField("What's your focus?", text: $intention)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14))
                .multilineTextAlignment(.center)

            Picker("Mode", selection: $mode) {
                ForEach(SessionMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Spacer(minLength: 0)

            DurationField(
                label: mode == .pomodoro ? "FOCUS" : "DURATION",
                minutes: mode == .pomodoro ? $focusMinutes : $minutes,
                range: 1...720
            )

            if mode == .pomodoro {
                DurationField(label: "BREAK", minutes: $breakMinutes, range: 1...120)
            }

            Spacer(minLength: 0)

            if let err = validationError {
                Text(err).foregroundColor(.red).font(.callout)
            }

            Button(action: start) {
                Text(mode == .pomodoro ? "Start pomodoro" : "Start lock-in")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(totalSeconds == 0 || parsed == nil)

            Text(mode == .pomodoro
                 ? "Subdomains are included automatically. Focus and break alternate until you stop it."
                 : "Subdomains are included automatically. Once a session starts, other apps open behind the lock window — expect to see it through.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text("build \(Self.buildStamp)")
                .font(.caption2)
                .foregroundColor(.secondary.opacity(0.5))
        }
    }

    // Stamped by build.sh into the bundle's Info.plist at build time, so a
    // running app can always be traced back to a specific build.
    static let buildStamp: String =
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"

    private var totalSeconds: Int { (mode == .pomodoro ? focusMinutes : minutes) * 60 }

    /// "50 min" / "1 h 15 min" — for the running focus total on the break screen.
    private func humanDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded()) / 60
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    private var parsed: (url: URL, host: String)? {
        let trimmed = urlString.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme),
              let host = url.host?.lowercased(),
              !host.isEmpty
        else { return nil }
        return (url, host)
    }

    private func format(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    private func start() {
        guard let (url, host) = parsed else {
            validationError = "Enter a valid domain."
            return
        }
        guard totalSeconds > 0 else {
            validationError = "Set a duration."
            return
        }

        // Login providers are always permitted: without them any sign-in flow
        // dead-ends mid-redirect, which makes the lock unusable rather than strict.
        var allowed: Set<String> = [host]
        for provider in authProviderHosts { allowed.insert(provider) }

        validationError = nil
        onStart(LockConfig(
            initialURL: url,
            allowedHosts: allowed,
            duration: TimeInterval(totalSeconds),
            userAgent: BrowserIdentity.userAgent,
            intention: intention.trimmingCharacters(in: .whitespacesAndNewlines),
            breakDuration: mode == .pomodoro ? TimeInterval(breakMinutes * 60) : nil
        ))
    }
}
