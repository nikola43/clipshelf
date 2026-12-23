# Testing Clipshelf

## Automated

```sh
swift test                      # 103 tests
swift test --sanitize=address   # the same, checking memory safety
```

They run on every push (GitHub Actions). They use a temporary data folder, a private pasteboard,
their own settings and a temporary home folder, so they never touch your clipboard history,
preferences, Keychain or AI tool configs.

| Area | What's covered |
| --- | --- |
| History (core) | dedupe, limits, pinboards, pins surviving clears and pruning, search, links, colours, saving and loading |
| Clipboard capture | text, rich text, links, files, PNG and TIFF images, own writes not recaptured, pause, concealed/transient markers, ignored apps, retention |
| Storage | 0700 folder and 0600 files, relaunch, corrupt file, image files deleted only when nothing uses them |
| Paste | rich vs plain text, files vs paths, images |
| Settings | privacy-friendly defaults, persistence, recorded and cleared shortcuts, shortcut matching |
| MCP server | HTTP parsing, hostile input and 5,000 fuzzed requests, token, Origin, methods, JSON-RPC, every tool, a real request over loopback, port limits |
| Shelf | filters by type and app, ⌘-click and ⇧-click selection, pasting several together, editing, renaming pinboards |
| Paste Stack | collects in order only while on, only the user's own ⌘V counts (not repeats, other modifiers or Clipshelf's own paste) |
| AI tool setup | Cursor, VS Code, Windsurf, Codex: creates, merges, backs up, replaces old tokens, refuses files it can't parse |

## By hand, before each release

These need a real screen, keyboard and other apps, so they aren't automated.

- [ ] Fresh install: the welcome window shows once; **Allow Accessibility** works.
- [ ] ⇧⌘V opens the shelf over a full-screen app and on a second display; Esc and clicking away close it.
- [ ] Return pastes into TextEdit; ⇧Return pastes plain text; ⌘1–⌘9 quick paste; double-click pastes.
- [ ] With **Paste to clipboard** chosen, nothing is typed; ⌘V pastes the item.
- [ ] Copy a password in 1Password or Passwords: it doesn't appear.
- [ ] Copy an image, a video file, a colour and a link: each preview looks right.
- [ ] Drag a card into Finder and into a text field.
- [ ] Create a pinboard, pin, rename by re-creating, switch with Tab and ⌘←/⌘→, delete.
- [ ] Record a new shortcut; the old one stops working, the new one works.
- [ ] Pause from the menu bar: copies aren't saved.
- [ ] MCP: turn on, **Connect AI Tool → Claude Code**, ask it to search the clipboard.
- [ ] Paste Stack: ⇧⌘C, copy three things, ⌘V three times in TextEdit: they arrive in copy order; the panel closes after the last.
- [ ] Space previews text, an image, a video (plays) and a PDF; arrows move the preview; Esc closes it first.
- [ ] Edit a text card, ⌘↩ saves; Esc cancels.
- [ ] ⌘-click three cards, Return pastes them on separate lines.
- [ ] Filter menu: Images, then an app; the tokens clear the filters.
- [ ] Rename a pinboard from its right-click menu.
- [ ] Erase History asks first, then empties the shelf.
- [ ] Quit and reopen: history and settings are kept.
