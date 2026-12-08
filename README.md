# Swapdeck

**Keep your work and personal Claude accounts signed in side by side on one Mac.**

Swapdeck is a small macOS menu bar app for people who use Claude Desktop with more than
one account: personal and work, or one account per client. Each account gets its own
copy of the app, with its own sign-in, chats, extensions and Dock icon, and you switch
between them with a click or <kbd>⌥⌘1</kbd>…<kbd>⌥⌘9</kbd>. No more signing out and back in.

> [!NOTE]
> Swapdeck is an independent, unofficial project. It is not affiliated with, endorsed by
> or sponsored by Anthropic. It relies on undocumented behaviour of Claude Desktop, so an
> update to Claude can break it.

## Features

- **One real copy of Claude per account.** Each has its own app ID, Dock icon (coloured
  letter badge), sign-in, chats, extensions and data folder. Your main Claude app is left
  untouched and becomes the "Personal" account.
- **Fast switching.** Click an account in the menu bar or press <kbd>⌥⌘1</kbd>…<kbd>⌥⌘9</kbd>.
  An account that isn't running is opened for you.
- **Sign-in links reach the right account.** Swapdeck receives `claude://` links (sign-in,
  MCP OAuth) and forwards each one to the account you were last using. *Safe sign-in*
  sends the next link to a chosen account for 2 minutes.
- **Notifications labelled by account.** Each copy notifies under its own name
  ("Claude Work"), so you know which account needs you.
- **Usage at a glance.** The menu bar shows the tightest usage limit of the account in
  front (`W 61%`), read from the history Claude Desktop already saves on disk. No
  sign-in and no network requests. Optional alerts at 90% and 100%.
- **Extensions & MCP.** Install an extension from one account into another in one click.
  Its settings (API keys, allowed folders) are never copied.
- **Claude Code per account (optional).** A `claude-<account>` command with its own login
  (`CLAUDE_CONFIG_DIR`), plus task-finished notifications labelled by account.
- **Health check.** Warns when two accounts are signed in to the same Claude account, when
  links aren't routed, or when a copy is missing.
- **Follows Claude updates.** When Claude updates itself, the copies are rebuilt from it
  (once each copy is closed).
- **English and French interface.**

## Requirements

- macOS 13 Ventura or later (Apple silicon or Intel)
- [Claude Desktop](https://claude.ai/download) installed in `/Applications`
- Xcode or the Xcode command line tools (`xcode-select --install`) to build

## Install

Swapdeck is distributed as source for now. Build it with:

```bash
git clone https://github.com/tudorneagu/swapdeck.git
cd swapdeck
bash scripts/build-app.sh
```

Then copy it to your Applications folder and open it:

```bash
cp -R build/Swapdeck.app ~/Applications/ && open ~/Applications/Swapdeck.app
```

The app is signed ad-hoc (not notarized). If macOS refuses to open it, right-click it in
Finder and choose **Open**.

## Getting started

1. Open Swapdeck and follow the welcome screens.
2. Choose **Add account…**, give it a name (for example "Work"), then **Create**.
3. After about 20 seconds the new copy of Claude opens: sign in with your other account.

Repeat for each account. Your existing Claude app stays the "Personal" account.

## How it works

For each extra account, Swapdeck makes an APFS clone of `/Applications/Claude.app` (no
extra disk space until files change) and gives it its own bundle identifier. A tiny
launcher inside the copy starts Claude with its own `--user-data-dir`, so accounts never
share data. The copy is then re-signed ad-hoc. Claude's own files, including `app.asar`,
are never modified, and Claude is never downloaded or redistributed.

| What | Where |
|---|---|
| Copies of Claude | `~/Applications/Swapdeck/Claude <Name>.app` |
| Each copy's data | `~/Library/Application Support/Swapdeck/Profiles/<name>/` |
| Account list, log | `~/Library/Application Support/Swapdeck/` |
| Claude Code accounts | `~/.claude-<name>/`, aliases in `~/.swapdeck/aliases.sh` |

## Privacy

Swapdeck makes no network requests and collects nothing. It only reads files Claude
Desktop already writes on your Mac (usage history, and the account identifier used for
the duplicate-account check). Extension settings, API keys and folder permissions are
never copied between accounts.

## Uninstall

In Swapdeck's settings, choose **Uninstall everything…**. It gives `claude://` links back
to Claude, removes the copies, the terminal commands (and their `~/.zshrc` line) and the
Claude Code notifications, then quits. You can keep or delete each copy's sign-in data.
Your main Claude app is not touched. Then delete `Swapdeck.app`.

## Known limitations

- Copies are re-signed ad-hoc, so passkey or hardware-key sign-in may fail in them. Email
  and Google sign-in work.
- Usage figures are approximate and only refresh while that account's copy is open.
  Reset times aren't stored by Claude, so they aren't shown.
- Chat and Cowork alerts come from Claude itself; only Claude Code alerts go through
  Swapdeck.
- Claude Desktop may change how it stores data at any time, which can break Swapdeck
  until it is updated.

## Feedback

Bug reports and ideas are welcome: please [open an issue](https://github.com/tudorneagu/swapdeck/issues)
with your macOS version, your Claude Desktop version and what happened. Pull requests
are not accepted; changes are made by the maintainer.

To build from source:

```bash
swift build                  # compile
bash scripts/build-app.sh    # build the .app into build/
```

## Acknowledgements

Swapdeck builds on the research and code of
[TrackMyUsage](https://github.com/frogbark/trackmyusage) (Apache-2.0) and
[claude-multiprofile](https://github.com/jmdarre-v/claude-multiprofile) (MIT). See
[NOTICE](NOTICE) for details.

## License

[Apache License 2.0](LICENSE). "Claude" is a trademark of Anthropic, used here only to
describe compatibility.
