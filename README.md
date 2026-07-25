# Lock In

A native macOS app for monotasking on a single website. Pick a URL and a duration; the app opens a borderless full-screen window locked to that domain. The menu bar and Dock hide, Cmd-Tab is disabled, other monitors black out, and navigation away from the chosen domain is blocked. When the timer ends you can keep going in free-flow mode (count-up, no countdown) or end the session and return to the entry screen.

Once a session is running, the lock window sits above every other app's window and disables Cmd-Tab and the Dock. Other apps can technically launch but their windows stay invisible behind the lock — including Activity Monitor. **In practice the only way out before the timer ends is to force-shut-down the machine** (hold the power button for ~10 seconds on a laptop). After the timer, the popover gives you an End Session button to return to the entry screen.

Apple Silicon only.

## Install

Download the latest `LockIn.app.zip` from the [Releases](../../releases) page, unzip, and drag `LockIn.app` into `/Applications`. The first launch may show "unidentified developer" since the build is ad-hoc signed — right-click → Open → Open in the dialog. After that, single-click works.

## Use

1. Open the app and enter the site you want to lock yourself into (e.g. `750words.com`, `docs.google.com`). Subdomains are included automatically — entering `google.com` covers `docs.google.com`, `accounts.google.com`, etc.
2. Optionally answer **What's your focus?** — whatever you write is shown in the timer popover during the session as a reminder of what you sat down to do.
3. Choose **Single session** or **Pomodoro**.
4. Set the duration on the hh:mm control. Each column has arrows that move it by one, and you can type into either column directly. Pomodoro defaults to 25 minutes focus / 5 minutes break; each mode remembers its own lengths.
5. Click **Start**. The browser fills the screen.
6. Hover the small ring in the top-right to see remaining time, return to the original URL, or end the session. Drag it if it's covering UI you need.

### Single session

When the timer ends you're asked to **Keep going** — free-flow mode, where the ring turns green and counts up with no limit — or **End session**, which returns to the setup screen. In free-flow, hover the ring and click **End session** to finish.

### Pomodoro

Focus and break alternate automatically until you stop it. When a focus block ends the lock releases and the setup window becomes a break screen with a countdown; a floating countdown also stays on top across all Spaces so the remaining break time is visible while you're in other apps.

To end a cycle: hover the floating countdown and click **End pomodoro**, or use **Stop pomodoro** on the break screen. Both return to setup without starting another focus block. **Focus now** skips the rest of the break. Cmd-Q also works during a break.

## What's enforced

- Top-level navigation away from the allowed domain is blocked. Iframes and subresources (captchas, OAuth widgets, embedded checkout, etc.) load freely.
- Menu bar, Dock, and Cmd-Tab are hidden / disabled while a session is active.
- The lock window covers all macOS Spaces and follows you across them.
- Other monitors are blacked out with a "Move lock-in here" button (in case the wrong screen got picked).
- Cmd-Q is intercepted; the only in-app way to quit is the End Session button.
- Cookies persist across sessions via `WKWebsiteDataStore.default()`, so logins to Google Docs / 750words / etc. survive restarts.
- The browser identifies itself as the version of Safari actually installed on the machine, read at launch. Sites behave differently per user agent — claiming an old Safari made Google Docs rasterize its document canvas at half resolution (blurry text), and claiming Chrome made 750words.com return 403 — so the version is never hardcoded and tracks OS updates automatically.
- 1Password's universal autofill panel (Cmd-Shift-Space by default) renders above the lock window and works as expected.
- Cmd-R reloads, Cmd-+/- zooms, Cmd-0 resets zoom, Cmd-C/V/X/A/Z all work via the (hidden) Edit menu.

## Notes

- This is not a kernel-level lock. Your account *can* technically still kill the process — via SSH from a second machine, fast-user-switching to a second account, or booting into Recovery — but none of those are reachable from inside an active session because Activity Monitor, Terminal, and any other app you launch all open behind the lock window.
- Microphone access is denied to all sites (suppresses the orange privacy indicator dot). Google Docs voice typing won't work as a result.
- Notifications and 1Password's quick-access panel render above the lock window — the level is intentionally `.floating` (not `.screenSaver`) so OS-level helpers can appear. Turn on Focus / Do Not Disturb to silence notifications during a session.
- Hot corners are out of scope. Disable any in System Settings before starting a session, otherwise they'll bypass the lock.
- Cmd-Space (Spotlight) is best-effort blocked at the in-app level. Even if it slips through and launches another app, that app's window stays behind the lock anyway.

## Build from source

Requires command-line tools (Xcode CLT or full Xcode) and an Apple Silicon Mac.

```
./build.sh           # produces ~/Library/Caches/LockInBuild/LockIn.app
./install.sh         # rebuilds, then copies into /Applications
```

The bundle is built outside the checkout on purpose. If the repo sits in an iCloud Drive or other file-provider synced folder, the sync daemon re-tags the bundle with `com.apple.FinderInfo` moments after signing, which invalidates the signature non-deterministically. Override the location with `LOCKIN_BUILD_DIR` if you want it elsewhere.

## License

MIT — see [LICENSE](LICENSE).
