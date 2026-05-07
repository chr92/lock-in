import SwiftUI

struct LockConfig {
    let initialURL: URL
    let allowedHosts: Set<String>
    let duration: TimeInterval
}

struct EntryView: View {
    @State private var urlString: String = ""
    @State private var hours: Int = 0
    @State private var minutes: Int = 10
    @State private var allowAuthProviders: Bool = true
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
        }
        .padding(20)
        .frame(width: 460, height: 420)
    }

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
            duration: TimeInterval(totalSeconds)
        ))
    }
}
