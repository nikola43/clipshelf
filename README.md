<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Clipshelf icon">
</p>

<h1 align="center">Clipshelf</h1>

<p align="center">
  <b>Everything you copy, one shortcut away.</b><br>
  A fast, private clipboard manager for macOS, written in Swift.
</p>

<p align="center">
  <a href="https://github.com/nikola43/clipshelf/releases/latest"><img src="https://img.shields.io/github/v/release/nikola43/clipshelf?style=flat-square&color=7856F2" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-1F9EB3?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6">
  <a href="https://github.com/nikola43/clipshelf/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/nikola43/clipshelf/ci.yml?style=flat-square&label=tests" alt="Tests"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-444?style=flat-square" alt="MIT licence"></a>
</p>

<p align="center">
  <a href="https://github.com/nikola43/clipshelf/releases/latest"><b>Download for Mac</b></a> ·
  <a href="#features">Features</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#ai-tools-mcp">AI tools</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

![The Clipshelf shelf, showing text, a colour, a link preview, an image and an image file](docs/shelf.png)

Press **⇧⌘V** in any app and your clipboard history slides up from the bottom of the screen. Pick a card, press **Return**, and it's pasted right where you were typing.

## Features

- **Every kind of copy.** Text, links, images and files, each on its own card with a live preview.
- **Rich previews.** Photos and videos show as thumbnails (videos with their length), colour codes like `#FF6B35` become swatches, and links can show the page's title and image.
- **Paste Stack.** Press **⇧⌘C**, copy several things, then each **⌘V** pastes the next one in the order you copied them. Great for filling in forms.
- **Quick preview.** Press **Space** on a card to see it full size: whole text, photos, videos that play, PDFs.
- **Edit and combine.** Fix a typo in a copied text before pasting it, or ⌘-click several cards and paste them together.
- **Filters.** Narrow the shelf to text, links, images, files or colours, or to one app.
- **Pinboards.** Keep snippets, brand colours or addresses on named boards that never expire.
- **Instant search.** Start typing as soon as the shelf opens. Every word must match; case and accents don't matter.
- **Paste your way.** Into the app you're using or just onto the clipboard, with or without formatting. Drag any card into another app.
- **Private by design.** History stays on your Mac in a folder only your user can read. Passwords that apps mark as concealed are never saved, password managers are ignored, and the shelf hides from screen sharing.
- **Keeps itself tidy.** Choose to keep history for a day, a week, a month, a year or forever.
- **Works with AI tools.** An optional local MCP server lets Claude, Codex, Cursor and others search your clipboard. Off until you turn it on.
- **Native and light.** SwiftUI and AppKit, no dependencies, a few megabytes.

## Install

1. Download **Clipshelf.zip** from the [latest release](https://github.com/nikola43/clipshelf/releases/latest) and unzip it.
2. Drag **Clipshelf.app** into **Applications**.
3. Open it. Clipshelf isn't notarized by Apple yet, so the first time macOS will block it:
   open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   Or run `xattr -dr com.apple.quarantine /Applications/Clipshelf.app` in Terminal.
4. Follow the welcome window. Allow **Accessibility** access so Clipshelf can paste for you; without it, Clipshelf copies the item and you press ⌘V yourself.

<p align="center"><img src="docs/welcome.png" width="520" alt="The welcome window"></p>

Clipshelf lives in the menu bar. Requires macOS 14 Sonoma or later, on Apple silicon or Intel.

## Keyboard shortcuts

| Keys | In the shelf |
| --- | --- |
| **⇧⌘V** | Open or close the shelf, from any app |
| **⇧⌘C** | Start or stop Paste Stack, from any app |
| Type | Search |
| **← →** | Choose a card |
| **Return** or double-click | Paste |
| **⇧ Return** | Paste as plain text |
| **⌘1 … ⌘9** | Quick paste one of the first nine cards |
| **Tab** / **⇧Tab** or **⌘→** / **⌘←** | Next / previous pinboard |
| **Space** | Preview the card full size |
| **⌘-click** / **⇧-click** | Select several cards; **Return** pastes them together |
| **⌘⌫** | Delete the card |
| **Esc** | Close |

Right-click a card to preview, edit, pin, paste as plain text or delete it. Right-click a pinboard to rename it. All of these keys can be changed in Settings.

## Settings

| | |
| --- | --- |
| ![General settings](docs/general.png) | ![Privacy settings](docs/privacy.png) |
| **General:** open at login, Dock icon, sounds, where to paste, plain text, how long to keep history | **Privacy:** screen sharing, link previews, concealed and transient content, ignored apps |
| ![Shortcut settings](docs/shortcuts.png) | ![MCP and AI tools settings](docs/ai.png) |
| **Shortcuts:** record your own, choose the quick paste and plain text keys | **MCP & AI Tools:** a local server and one-click setup for AI apps |

## AI tools (MCP)

Turn on **Settings → MCP & AI Tools** and Clipshelf runs an [MCP](https://modelcontextprotocol.io) server at `http://127.0.0.1:47821/mcp`. Then choose **Connect AI Tool…** to add it to **Claude Code, Claude Desktop, Codex, Cursor, VS Code or Windsurf** in one click (their config file is backed up first), or **Custom Tool…** for the URL and token.

| Tool | What it does |
| --- | --- |
| `search_clipboard` | Search history or a pinboard, newest first, optionally by type |
| `get_clip` | One clip in full: text, file paths or the image itself |
| `list_pinboards` | Pinboard names and sizes |
| `copy_to_clipboard` | Put a clip back on the clipboard |

Then ask things like *"find the address I copied yesterday"* or *"use the SQL query I copied earlier"*.

The server only accepts connections from your own Mac, every request needs a token that's stored in your Keychain, and requests from web pages are refused. **Advanced…** lets you change the port or make a new token.

## Privacy

- Your clipboard history is stored in `~/Library/Application Support/Clipshelf`, readable only by your user. Nothing leaves your Mac unless you turn on link previews.
- Items that apps mark as concealed or transient ([nspasteboard.org](http://nspasteboard.org) markers, used by most password managers) are skipped.
- Keychain Access, Passwords, 1Password, Bitwarden and KeePassXC are ignored by default. Add any app you like.
- Link previews are off by default, because fetching a preview visits the page.
- The shelf is hidden from screenshots and screen sharing unless you allow it.

## Build from source

Needs Xcode 16 or later (Swift 6).

```sh
git clone https://github.com/nikola43/clipshelf.git
cd clipshelf
swift test               # 103 tests, see docs/TESTING.md
./build.sh --install     # builds Clipshelf.app and copies it to /Applications
```

`build.sh` signs with your Apple Development certificate if you have one, so the Accessibility permission survives rebuilds. `UNIVERSAL=1` builds for Apple silicon and Intel; `scripts/release.sh 1.2.0` makes a release.

```
Sources/
  ClipshelfCore/      history, pinboards, search and retention (pure Swift, tested)
  Clipshelf/
    ClipboardMonitor  watches the clipboard, privacy filters, link previews
    Panel             the shelf, cards and keyboard handling
    SettingsView      the Settings window
    MCPServer         local MCP server (Network.framework)
    AIConnector       one-click setup for AI tools
scripts/              app icon and release scripts
```

## License

[MIT](LICENSE)
