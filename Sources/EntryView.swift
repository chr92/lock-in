import SwiftUI

// The user agent materially changes how sites behave, and a *stale* one is
// actively harmful — claiming Safari 18.3 made Google Docs take a legacy code
// path that rasterized the document canvas at half size (verified: 452x168
// backing for 904x336 css), producing blurry text. Claiming Chrome makes
// 750words.com return 403. So the default reports Safari at whatever version
// is actually installed on this machine, which stays correct over time.
enum BrowserIdentity: String, CaseIterable, Identifiable {
    case safari = "Safari"
    case chrome = "Chrome"
    case system = "System default"

    var id: String { rawValue }

    /// Version of Safari installed on this machine, e.g. "26.5".
    static var installedSafariVersion: String? {
        guard let info = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist"),
              let version = info["CFBundleShortVersionString"] as? String,
              !version.isEmpty
        else { return nil }
        return version
    }

    /// nil means leave WKWebView's own user agent alone.
    var userAgent: String? {
        switch self {
        case .safari:
            // Never hardcode a version — a stale one silently degrades sites.
            // If Safari can't be found, fall back to the stock agent rather
            // than guessing a version number.
            guard let version = Self.installedSafariVersion else { return nil }
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
                 + "(KHTML, like Gecko) Version/\(version) Safari/605.1.15"
        case .chrome:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
                 + "(KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36"
        case .system:
            return nil
        }
    }

    var subtitle: String {
        switch self {
        case .safari:
            return Self.installedSafariVersion.map { "Reports Safari \($0) (installed version)" }
                ?? "Safari not found — using the built-in agent"
        case .chrome:
            return "Only if a site misbehaves under Safari"
        case .system:
            return "WKWebView's own agent; some sites warn about it"
        }
    }
}

struct LockConfig {
    let initialURL: URL
    let allowedHosts: Set<String>
    let duration: TimeInterval
    let userAgent: String?
}

struct EntryView: View {
    @State private var urlString: String = ""
    @State private var hours: Int = 0
    @State private var minutes: Int = 10
    @State private var allowAuthProviders: Bool = true
    @State private var identity: BrowserIdentity = .safari
    @State private var validationError: String?

    let onStart: (LockConfig) -> Void

    private let authProviderHosts: [String] = [
        "accounts.google.com",
        "appleid.apple.com",
        "login.microsoftonline.com",
        "login.live.com",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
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

            VStack(alignment: .leading, spacing: 6) {
                Text("Duration").font(.caption).foregroundColor(.secondary)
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

            Toggle("Allow login redirects (Google, Apple, Microsoft)", isOn: $allowAuthProviders)
                .font(.callout)

            VStack(alignment: .leading, spacing: 4) {
                Picker("Identify as", selection: $identity) {
                    ForEach(BrowserIdentity.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(identity.subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            if let err = validationError {
                Text(err).foregroundColor(.red).font(.callout)
            }

            Spacer(minLength: 0)

            Button(action: start) {
                Text("Start Lock-In")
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
        .padding(20)
        .frame(width: 460, height: 470)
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
            userAgent: identity.userAgent
        ))
    }
}
