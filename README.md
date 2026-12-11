# AI Usage Meter

A Mac menu-bar helper that reads your AI usage limits, plus an iPhone app with a landscape Desk mode and a StandBy widget. They talk over your local Wi-Fi, with no server, no iCloud, and only a free Apple account.

More detail lives in [docs/DETAILS.md](docs/DETAILS.md).

## What it looks like

<table>
  <tr>
    <td align="center" width="60%">
      <img src="docs/images/desk-mode.png" alt="iPhone Desk mode" width="480"><br>
      <sub><b>iPhone Desk mode</b></sub>
    </td>
    <td align="center" rowspan="2" width="40%">
      <img src="docs/images/mac-menu.png" alt="Mac menu-bar panel" width="300"><br>
      <sub><b>Mac menu-bar helper</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/images/standby-widget.png" alt="Small widget in StandBy" width="480"><br>
      <sub><b>StandBy widget</b></sub>
    </td>
  </tr>
</table>

## Setup

1. **Xcode and Apple ID.** Install Xcode from the App Store, open it once, then add your Apple ID under Xcode > Settings > Accounts. Your free Personal Team is enough. It is already pinned in `project.yml`.
2. **Generate the project.** In Terminal, from this repo:
   ```sh
   brew install xcodegen && xcodegen generate
   open AIUsageMeter.xcodeproj
   ```
   Run `xcodegen generate` again after a pull.
3. **Run the Mac helper.** Pick the `AIUsageMac` scheme and press Run. Allow **Local Network** when macOS asks. From the menu-bar item, copy the **pairing key** and the **URL** (`http://Your-Mac.local:8787`).
4. **Run the iPhone app.** Plug in the iPhone, pick the `AIUsageiOS` scheme and your phone, and press Run.
   - If it says Untrusted Developer: **Settings > General > VPN & Device Management**, trust your developer certificate.
   - Allow **Local Network** when iOS asks.
   - Tap the **gear**, paste the URL and the pairing key, then **Save pairing**.
5. **Turn the phone sideways** for Desk mode. Plug it into power.

## Providers

Each source is a switch in the Mac menu.

| Switch | What it needs | Official? |
| --- | --- | --- |
| Claude status line | The status-line hook below. | Yes |
| Claude OAuth usage | Nothing extra; uses Claude Code's login. Off by default. | No |
| Codex usage API | Codex CLI login (`~/.codex/auth.json`). Use this switch: Codex CLI 0.15x+ no longer writes session jsonl. | No |
| Codex session logs | Old Codex CLI only. | Local file |
| Cursor | Paste the `WorkosCursorSessionToken` cookie from your browser. It expires. | No |
| OpenRouter | API key. | Yes |
| OpenAI admin | Admin key. Shows spend; set a monthly budget for a percentage. | Yes |
| Anthropic admin | Admin key. Shows spend; set a monthly budget for a percentage. | Yes |
| xAI balance | Management key and team id. | Yes |

**Claude status-line hook:** copy `Scripts/claude-statusline.sh` to `~/.claude/statusline.sh` (`chmod +x`) and point `statusLine.command` in `~/.claude/settings.json` at it. If you already have a status-line script, add a call to it from yours instead of replacing it. The script saves the limits to `~/.usage-meter/claude.json`.

## Desk mode and widget

- Desk mode refreshes every 30 seconds.
- The widget refreshes on its own about every 15–60 minutes, or right away when the app is open.
- Night dim: from 22:00 to 07:00 Desk mode turns dim red and lowers the brightness.
- Thresholds: 75% turns amber, 90% turns red.

## Troubleshooting

- **No Local Network prompt:** turn it on under **System Settings / Settings > Privacy & Security > Local Network** for AI Usage Meter or AI Usage.
- **Phone can't find the Mac:** check that both are on the same Wi-Fi (guest networks often block it) and paste `http://Your-Mac.local:8787` in the app settings.
- **Phone app won't open after 7 days:** the free profile expired. Plug in the phone and press Run in Xcode.
- **Port 8787 in use:** another copy of the helper is running. Quit it from its menu-bar item, then start it again.
- **Cursor shows HTTP 401:** the cookie expired. Paste a fresh `WorkosCursorSessionToken`.
- **Widget never matches the app:** use the App Group fallback in `Apps/Shared/FallbackConfig.swift` (see [docs/DETAILS.md](docs/DETAILS.md)).
