# Lock In

A native macOS app for monotasking on a single website. Pick a URL and a duration; the app opens a borderless full-screen window locked to that domain. The menu bar and Dock hide, Cmd-Tab is disabled, other monitors black out, and navigation away from the chosen domain is blocked. When the timer ends you can keep going in free-flow mode (count-up, no countdown) or end the session and return to the entry screen.

This is a soft lock by design. Force-quit via Activity Monitor, `kill` from a Terminal, restart, or logout still works. The goal is to remove distractions, not to be a kernel-level barrier.

Apple Silicon only.

## Install

Download the latest `LockIn.app.zip` from the [Releases](../../releases) page, unzip, and drag `LockIn.app` into `/Applications`. The first launch may show "unidentified developer" since the build is ad-hoc signed — right-click → Open → Open in the dialog. After that, single-click works.

## Use

1. Open the app and enter the site you want to lock yourself into (e.g. `750words.com`, `docs.google.com`). Subdomains are included automatically — entering `google.com` covers `docs.google.com`, `accounts.google.com`, etc.
2. Pick a duration. Below 5 minutes the stepper goes in 1-minute increments, otherwise 5.
3. Click **Start Lock-In**. The browser fills the screen.
4. Hover the small ring in the top-right to see remaining time. Drag it if it's covering UI you need.
5. When the timer ends, choose **Keep going** (free-flow mode, ring turns green, count-up clock) or **End session**.

In free-flow mode, hover the ring and click **End session** in the popover to return to the entry screen.

## What's enforced

- Top-level navigation away from the allowed domain is blocked. Iframes and subresources (captchas, OAuth widgets, embedded checkout, etc.) load freely.
- Menu bar, Dock, and Cmd-Tab are hidden / disabled while a session is active.
- The lock window covers all macOS Spaces and follows you across them.
- Other monitors are blacked out with a "Move lock-in here" button (in case the wrong screen got picked).
- Cmd-Q is intercepted; the only in-app way to quit is the End Session button.
- Cookies persist across sessions via `WKWebsiteDataStore.default()`, so logins to Google Docs / 750words / etc. survive restarts.
- 1Password's universal autofill panel (Cmd-Shift-Space by default) renders above the lock window and works as expected.
- Cmd-R reloads, Cmd-+/- zooms, Cmd-0 resets zoom, Cmd-C/V/X/A/Z all work via the (hidden) Edit menu.

## What's not enforced

- Activity Monitor → Force Quit, `kill -9`, restart, and logout still terminate the app.
- Cmd-Space (Spotlight) is best-effort blocked. macOS handles Spotlight as a system hotkey, so an in-app key monitor doesn't reliably catch it. Disable in **System Settings → Keyboard → Keyboard Shortcuts → Spotlight** if it leaks.
- Hot corners are out of scope — they bypass everything. Disable while you're using the app.
- Microphone access is denied to all sites (suppresses the orange privacy indicator dot). Google Docs voice typing won't work.
- Notifications and other apps' floating panels can render above the lock window — the window level is intentionally `.floating` (not `.screenSaver`) so 1Password and OS dialogs work. Use Focus / Do Not Disturb to silence notifications during a session.

## Build from source

Requires command-line tools (Xcode CLT or full Xcode) and an Apple Silicon Mac.

```
./build.sh           # produces build/LockIn.app
./install.sh         # copies it into /Applications
```

`build.sh` invokes `make-icon.sh` automatically if `Resources/AppIcon.icns` is missing. The icon is committed to the repo, so this normally doesn't run.

## License

MIT — see [LICENSE](LICENSE).
