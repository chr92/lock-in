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
}

struct EntryView: View {
    @ObservedObject var pomodoro: PomodoroState

    @State private var urlString: String = ""
    @State private var hours: Int = 0
    @State private var minutes: Int = 10
    @State private var breakMinutes: Int = 5
    @State private var mode: SessionMode = .single
    @State private var allowAuthProviders: Bool = true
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
        .frame(width: 460, height: 560)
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
                Text("\(pomodoro.completedFocusBlocks) focus block\(pomodoro.completedFocusBlocks == 1 ? "" : "s") done")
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Lock In")
                .font(.system(size: 28, weight: .bold))

            Text("One site. One window. No escape until the timer ends.")
                .font(.callout)
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Site").font(.caption).foregroundColor(.secondary)
                TextField("https://docs.google.com", text: $urlString)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                Text("Subdomains of the entered host are included automatically.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Picker("Mode", selection: $mode) {
                ForEach(SessionMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 6) {
                Text(mode == .pomodoro ? "Focus length" : "Duration")
                    .font(.caption).foregroundColor(.secondary)
                HStack(spacing: 16) {
                    Stepper("\(hours) h", value: $hours, in: 0...12)
                        .frame(maxWidth: 110)
                    Stepper(
                        "\(minutes) min",
                        onIncrement: { minutes = bumpMinutes(minutes, up: true) },
                        onDecrement: { minutes = bumpMinutes(minutes, up: false) }
                    )
                    .frame(maxWidth: 130)
                }
            }

            if mode == .pomodoro {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Break length").font(.caption).foregroundColor(.secondary)
                    Stepper(
                        "\(breakMinutes) min",
                        onIncrement: { breakMinutes = min(60, bumpMinutes(breakMinutes, up: true)) },
                        onDecrement: { breakMinutes = max(1, bumpMinutes(breakMinutes, up: false)) }
                    )
                    .frame(maxWidth: 130)
                    Text("Focus and break alternate until you stop it. A floating countdown stays on screen during the break.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Toggle("Allow login redirects (Google, Apple, Microsoft)", isOn: $allowAuthProviders)
                .font(.callout)

            if let err = validationError {
                Text(err).foregroundColor(.red).font(.callout)
            }

            Spacer(minLength: 0)

            Button(action: start) {
                Text(mode == .pomodoro ? "Start Pomodoro" : "Start Lock-In")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(totalSeconds == 0 || parsed == nil)

            Text("Once started: menu bar and Dock hide, Cmd-Tab is disabled, the window covers all Spaces. Force-quit via Activity Monitor or Terminal still works — this is a soft lock.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("build \(Self.buildStamp)")
                .font(.caption2)
                .foregroundColor(.secondary.opacity(0.6))
        }
    }

    // Stamped by build.sh into the bundle's Info.plist at build time, so a
    // running app can always be traced back to a specific build.
    static let buildStamp: String =
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"

    private var totalSeconds: Int { hours * 3600 + minutes * 60 }

    // 1-minute steps below 5; 5-minute steps at 5 and above. Decrementing from 5
    // drops to 4 (not 0) so you can ratchet finely once you're in the low range.
    private func bumpMinutes(_ current: Int, up: Bool) -> Int {
        if up {
            let next = current < 5 ? current + 1 : current + 5
            return min(59, next)
        } else {
            let next = current <= 5 ? current - 1 : current - 5
            return max(0, next)
        }
    }

    private var parsed: (URL, String)? {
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
            validationError = "Enter a valid URL."
            return
        }
        guard totalSeconds > 0 else {
            validationError = "Set a duration."
            return
        }

        var allowed: Set<String> = [host]
        if allowAuthProviders {
            for h in authProviderHosts { allowed.insert(h) }
        }

        validationError = nil
        onStart(LockConfig(
            initialURL: url,
            allowedHosts: allowed,
            duration: TimeInterval(totalSeconds),
            userAgent: BrowserIdentity.userAgent,
            breakDuration: mode == .pomodoro ? TimeInterval(breakMinutes * 60) : nil
        ))
    }
}
