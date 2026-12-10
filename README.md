# AI Usage Meter

A free, phone-and-Mac desk display for AI usage limits. The Mac reads each provider, keeps the keys, and serves one JSON snapshot on your Wi-Fi. The iPhone finds that Mac with Bonjour and shows a landscape Desk mode: a large clock, ring gauges, the screen left on, and a red night palette from 22:00 to 07:00.

There is no server, no iCloud, and no paid Apple account. A free Personal Team is enough. Remote push, CloudKit, and TestFlight are not used.

The same `GET /usage.json` is what an ESP32 on the same Wi-Fi can poll. This repo does not include that firmware.

## What is in the repo

| Piece | Where | Role |
| --- | --- | --- |
| `AIUsageCore` | `Sources/AIUsageCore` | Models, parsers, snapshot building, thresholds. Tested on Linux. |
| Mac helper | `Apps/Mac` | Menu-bar app. Reads sources every 60–120 seconds, serves port 8787, advertises `_aiusage._tcp`. |
| iPhone app | `Apps/iOS` | Desk mode, portrait list and detail, settings. |
| Widget | `Apps/Widget` | Small and medium, including StandBy. Reads the App Group cache, or fetches the Mac if App Groups are off. |
| Shared SwiftUI | `Apps/Shared` | Rings, colours, and the phone-side cache. Compiled into the app and the widget only. |

Provider keys and the Mac’s pairing token live in the macOS Keychain. The phone stores only the pairing token and the Mac’s address. Provider secrets never go into the JSON.

## Before you start

- A Mac on macOS 14 or later (this was written for macOS 26) and an iPhone on iOS 17 or later.
- Both devices on the same Wi-Fi. Guest networks often block Bonjour and device-to-device traffic.
- A normal Apple ID. You do not enrol in the paid Developer Program.
- [Homebrew](https://brew.sh).
- Xcode, installed in the next section.

The iOS Simulator does not enforce Local Network privacy the way a phone does. Pair and test on a real iPhone.

## 1. Install Xcode and sign in for free

1. Install **Xcode** from the Mac App Store. Open it once and let it install the extra components.
2. In Xcode, open **Settings → Accounts** (on older Xcode this is **Preferences → Accounts**).
3. Click **+** and sign in with your Apple ID.
4. Select the account. The team list should show a **Personal Team**. That team costs nothing. You do not create keys or a paid membership.

## 2. Generate the Xcode project

In Terminal, from this repo:

```sh
brew install xcodegen
xcodegen generate
open AIUsageMeter.xcodeproj
```

`xcodegen generate` reads `project.yml` and writes `AIUsageMeter.xcodeproj`. The project file is gitignored so the YAML stays the source of truth. Run the command again after you pull.

The shared library is a Swift package in this repo. You can run its tests without Xcode:

```sh
swift test
```

## 3. Run the Mac helper

1. In the scheme menu, choose **AIUsageMac**.
2. Select the **AIUsageMac** target, open **Signing & Capabilities**, and set **Team** to your Personal Team. Leave **Automatically manage signing** on.
3. Confirm **App Sandbox** is off. The helper reads `~/.claude` and `~/.codex` and listens on the LAN. Hardened Runtime is off for the same reason. This app is for your own Mac, not the App Store.
4. Press **Run**.
5. The first time it advertises, macOS asks for **Local Network**. Allow it. If you miss the prompt: **System Settings → Privacy & Security → Local Network**, and enable **AI Usage Meter**.
6. A menu-bar item appears, titled **AI** until the first percentage arrives. It has no Dock icon.
7. In the menu, copy the **pairing key** and the URL, which looks like `http://Your-Mac.local:8787`.

The helper generates the pairing key on first launch and stores it in the Keychain. **New key** replaces it. Phones keep working only after you paste the new key.

Leave **Prevent idle sleep** on if the phone should keep updating while the Mac display is off. Closing the laptop lid still sleeps the Mac. The menu item **Start at login** uses `SMAppService`.

Default poll is every 90 seconds. The stepper allows 60, 90, or 120.

## 4. Claude Code status line

This is the documented way to read the 5-hour and 7-day plan windows. It does not use an API key. The file appears after Claude Code has received at least one reply in a session, and only for Pro, Max, or Ultra (or a gateway spend limit). Each window can be missing.

```sh
mkdir -p ~/.claude ~/.usage-meter
cp Scripts/claude-statusline.sh ~/.claude/statusline.sh
chmod +x ~/.claude/statusline.sh
```

Add this to `~/.claude/settings.json` (merge it with the JSON you already have):

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline.sh"
  }
}
```

Send one message in Claude Code, then check that `~/.usage-meter/claude.json` exists and that the menu shows Claude. The script prints a short `5h` / `7d` line back to Claude Code and writes the full JSON for the helper.

The status line runs when Claude Code has something new to report. It does not tick by itself while the session is idle, which is fine: the percentages do not move then either. If you want the script re-run on a timer as well, add `"refreshInterval": 60` inside `statusLine`.

## 5. Turn sources on or off

Each source is a switch in the Mac menu. A failure becomes that provider’s `error` and leaves the others alone.

| Source | Default | Official? | What you store |
| --- | --- | --- | --- |
| Claude status line | On | Yes. [Claude Code status line](https://code.claude.com/docs/en/statusline) | Nothing. Local file only. |
| Claude OAuth usage | Off | **No. Undocumented.** `GET https://api.anthropic.com/api/oauth/usage` | Optional token override, or `~/.claude/.credentials.json`, or Claude Code’s Keychain item. macOS may prompt for that item. |
| Codex session logs | On | Observed local format, not a public file spec. `~/.codex/sessions/**/*.jsonl` | Nothing. The token stays in `~/.codex/auth.json` and is not read unless the API switch is on. |
| Codex usage API | Off | **No. Undocumented.** `GET https://chatgpt.com/backend-api/wham/usage` | Uses `tokens.access_token` and `tokens.account_id` from `~/.codex/auth.json`. The token is not copied to the phone. |
| Cursor | Off | **No. Undocumented.** `GET https://cursor.com/api/usage-summary` | Paste the `WorkosCursorSessionToken` cookie from the browser dashboard. It expires. |
| OpenRouter | Off | Yes. `GET https://openrouter.ai/api/v1/key` | API key. |
| OpenAI admin | Off | Yes. `GET /v1/organization/costs` and, when it works, completions usage. | **Admin** key, not a normal secret key. This is spend, not remaining quota. Set a monthly budget in the menu if you want a percentage. |
| Anthropic admin | Off | Yes, legacy cost report that Anthropic still documents. Amounts are USD cents. | Admin key (`x-api-key`). Spend only, unless you set a monthly budget. The request sends `anthropic-version: 2026-10-21`. |
| xAI balance | Off | Yes. Management API prepaid balance, not an inference key. | Management key and team id. `total.val` is USD cents and is negative while credit remains. |

Windows are named from their length, not from “primary” or “secondary”: 18000 seconds or 300 minutes is `5h`, 604800 seconds or 10080 minutes is `7d`.

Codex logs ignore a later snapshot whose `limit_id` is not `codex`, so an empty premium record does not wipe the real windows. If the usage API is on and fails, the helper keeps the log reading.

Claude OAuth is optional and off by default. If it fails, the status-line file is still shown. Community captures in 2026 report `utilization` as a 0–100 percentage (`1.0` means 1%, `54.0` means 54%). A value strictly between 0 and 1 is treated as a fraction so an older 0.54 payload still reads as 54%.

## 6. Run the iPhone app and pair it

1. Plug in the iPhone and trust the computer.
2. Choose the **AIUsageiOS** scheme and your iPhone as the run destination. Do not use a simulator for the network test.
3. Select the **AIUsageiOS** target and the **AIUsageWidget** target. Set **Team** to the same Personal Team on both.
4. Press **Run**.
5. If the phone says **Untrusted Developer**, open **Settings → General → VPN & Device Management**, trust your developer certificate, and run again.
6. The app starts Bonjour in the foreground so iOS can show **Local Network**. Tap **Allow**. If it never appears, or discovery stays on “Allow Local Network”: **Settings → Privacy & Security → Local Network**, and enable **AI Usage**. The prompt only appears when the app is in the foreground. A background check is denied silently.
7. Open **Settings** in the app (the gear, in portrait or on the Desk screen).
8. If the Mac was found, tap its URL. Otherwise paste `http://Your-Mac.local:8787`. Use the `.local` name. Plain IP addresses are a poor fit for App Transport Security even with local networking allowed.
9. Paste the pairing key. Dashes and spaces are ignored. Tap **Save pairing**.
10. Pull to refresh on the Usage list, or wait for the next Desk refresh. You should see the same numbers as the Mac menu.

Turn the phone sideways for **Desk mode**. The clock is on the left, the gauges on the right. The idle timer is disabled while that landscape view is on screen, so the display stays up. Plug the phone into power.

From 22:00 to 07:00 the palette switches to dim red and the app lowers the screen brightness to about 15%, then restores the previous brightness at 07:00, when you rotate back to portrait, when you leave the app, or when the scene is no longer active. **Preview night appearance** changes the colours only, not the brightness. You can change the hours, the 30 second refresh (15–120), and the warn / alert thresholds. Defaults are **75%** (amber, “running low”) and **90%** (red, “almost out”). At night every ring uses the red palette, including ones that are under the threshold.

**Notify near limit** sends a local notification when a window crosses a threshold upward. Local notifications do not need a paid account. Grant notification permission when iOS asks.

Portrait is the utility UI: a provider list (pull to refresh, stale if the snapshot is older than 5 minutes), a detail screen with the reset countdown, a pace line, and a 7-day sparkline built from fetches, and Settings. A widget tap opens `aiusage://provider/<id>`.

## 7. Widget and the App Group check

The widget is built and embedded with the iPhone app. After the first successful fetch:

1. On the Home Screen, add the **AI usage** widget. Use the small size, the medium size, or both.
2. Small is the StandBy size: a ring, thicker when StandBy removes the card, and a word label (“running low” / “almost out”) when a threshold is crossed. In StandBy Night the system desaturates the widget; the ring is marked accentable so that tint still shows the level.
3. Medium is a compact list of up to five rows.
4. While the app is in the foreground it calls `reloadTimelines(ofKind: "AIUsage")` after each fetch. On its own, the widget asks for a refresh about every 15 minutes and iOS will often make that 15–60 minutes. If the Mac cannot be reached, the widget shows the last snapshot and the word **stale**.

**App Group test, on day one.** Settings shows the group id `group.com.aiusage.meter`. Fetch once in the app, then look at the widget. The updated time should move without waiting for the widget’s own budget, as long as you fetched from the foreground.

If Xcode refuses to sign because the Personal Team cannot use App Groups:

1. In `Apps/Shared/FallbackConfig.swift`, set `useAppGroup` to `false`.
2. Set `macBaseURL` to the Mac’s URL and `pairingToken` to the key from the menu.
3. Remove the App Groups entitlement from both targets if signing still fails (or delete the `com.apple.security.application-groups` array in `Apps/iOS/iOS.entitlements` and `Apps/Widget/Widget.entitlements`).
4. Build and run again. The app and the widget no longer share a cache. Each one requests `GET /usage.json` with the compiled-in URL and token. The widget’s own timeline does that fetch. It will be 15–60 minutes behind unless you open the app.

Keep the group id string in `FallbackConfig.appGroupID` identical to the entitlements if you leave App Groups on.

## 8. Re-sign every 7 days

A free provisioning profile expires **7 days** after it is issued. The app remains installed but stops opening until you install it again from Xcode. Its data is kept.

Plug the phone into the Mac, open the project, and press **Run**. Put a weekly reminder on your calendar. The Mac helper is a Mac app you run yourself; it does not have the same 7-day phone limit, but you still launch it from Xcode or from a copy you ran once. Login items point at the last built app, so a move or a clean build can require running it once more.

A free account allows a small number of your own apps on one device (commonly 3). This project installs as one app. The widget is inside that app, not a second install.

## 9. Same JSON for an ESP32

```http
GET /usage.json HTTP/1.1
Host: Your-Mac.local:8787
Authorization: Bearer yourpairingkey
```

`GET /health` needs no token and returns `{"ok":true}`. Anything else is 404. A bad or missing token is **401 Unauthorized** with `{"error":"unauthorized"}`.

```json
{
  "updated_at": 1765350000,
  "providers": [
    {
      "id": "claude",
      "label": "Claude Code",
      "windows": [
        { "name": "5h", "used_pct": 34, "resets_at": 1765362000 },
        { "name": "7d", "used_pct": 12, "resets_at": 1765800000 }
      ]
    },
    {
      "id": "openrouter",
      "label": "OpenRouter",
      "credits": { "remaining_usd": 18.4, "limit_usd": 25 }
    },
    { "id": "xai", "label": "xAI", "error": "timeout" }
  ]
}
```

Times are Unix seconds. Extra keys (`source`, `note`, `unofficial`, `spent_usd`) can be ignored. Spend-only providers omit `windows` and set `credits.spent_usd`. The phone colours gauges at 75% and 90%. An older ESP32 sketch in the design notes used 70% and 90%. Use the same numbers in both places if you build that gauge.

Check from another machine on the Wi-Fi:

```sh
curl -sS -H "Authorization: Bearer YOUR_KEY" http://Your-Mac.local:8787/usage.json
```

## Troubleshooting

**The menu bar app is not there.** Confirm the **AIUsageMac** scheme ran, and look for **AI** or a percentage on the menu bar. `LSUIElement` hides the Dock icon on purpose.

**macOS never asked for Local Network.** Toggle the helper off and on, or remove and re-add it under **System Settings → Privacy & Security → Local Network**. Advertising the Bonjour service is what triggers the prompt.

**The phone says it is searching, or “Allow Local Network”.** You are not on the same Wi-Fi, the network blocks multicast, or Local Network is denied. The simulator will not show this reliably. Open the app in the foreground and watch for the alert.

**Bonjour finds nothing, but you know the URL.** Paste `http://Your-Mac.local:8787` in Settings. The host is also in the Bonjour TXT record as `host` and `port`.

**HTTP 401.** The pairing key does not match. Copy it again from the Mac menu. Dashes do not matter. **New key** invalidates the old one.

**curl works on the Mac and fails from the phone.** The Mac firewall is blocking incoming connections, or you used an IP address the phone will not load. Allow incoming connections for the helper, and use the `.local` name. `NSAllowsLocalNetworking` is set on the app and the widget.

**Port 8787 is in use.** Change is not exposed as a separate UI beyond the config file `~/.usage-meter/config.json` (`port`). After editing, restart the helper. The phone URL must use the same port. The default is 8787.

**Claude stays on “no rate limits yet”.** Open Claude Code, accept the workspace trust prompt, and send a message. `rate_limits` is absent until the first response, and absent on API-key sessions that are not a Pro, Max, Ultra, or gateway plan. Confirm `~/.usage-meter/claude.json` contains `rate_limits`.

**Codex stays on “no rate limits in Codex logs”.** Run Codex once so it writes `~/.codex/sessions/.../rollout-*.jsonl`. The helper reads the tail of the newest files and the last `rate_limits` object whose `limit_id` is `codex` or missing. The optional usage API is a separate switch and is undocumented.

**Cursor returns HTTP 401.** The cookie expired. Copy `WorkosCursorSessionToken` again from the dashboard cookies. This endpoint is unofficial.

**OpenAI or Anthropic returns HTTP 401 or 403.** The key is not an admin key, or it is a workspace key. These calls report spend. They do not know how much quota is left unless you type a monthly budget.

**xAI returns HTTP 401 or 404.** Use a management key from the xAI console, not an inference key, and the team id from that console. A team that has never bought prepaid credit may not have a balance. The amount is cents, negative while you still have credit (`-2317` means $23.17 left).

**One provider is an error and the others are blank.** That should not happen: each collector catches its own failure. If the whole snapshot is old, the helper itself is not ticking. Check that it is running and the Mac is awake.

**The widget never matches the app.** Do the App Group test above. If the group is not actually shared, switch on the `FallbackConfig.swift` fallback and rebuild.

**Desk mode dims and does not come back.** Leave the landscape view, or lock and unlock the phone. Apple restores the previous brightness after unlock even if the app was killed while dimmed. The app also writes the saved brightness back when Desk mode closes.

**The phone app will not open after a week.** The free profile expired. Plug in and press Run.

**“No profiles for …” or a bundle id error.** Pick the Personal Team on both the app and the widget. If the App Group is the part that fails, use the fallback in section 7.

## What was tested, and what was not

Tested on Linux with Swift 6.2.1, `swift test` in this repo: JSON contract, thresholds (75 / 90 and the words), night window, pace, history, HTTP parsing (including `401 Unauthorized` rather than `401 OK`), pairing tokens, every provider parser against captured response shapes, and snapshot building when one source fails.

Not compiled and not run, because this environment has no Xcode or Apple SDK:

- The Mac menu-bar app, Keychain, `NWListener`, and Bonjour advertisement.
- The iPhone app, Desk mode layout on a device, idle timer, brightness, local notifications, and Bonjour browse.
- The widget extension, App Groups, and `reloadTimelines`.

So the SwiftUI and Network code is careful, but it has not been type-checked by the Apple SDK. The first Xcode build is the check for those targets. Expect to fix a signature if an `NWBrowser` or `NWTXTRecord` overload differs from the SDK this was written against. The parsers and the JSON the phone decodes are the part the tests cover.

## Layout of a reading

Gauges use the provider colour until the warn threshold, then amber `#FFA928`, then red `#FF4D5E`. Night replaces every ring with `#FF5A45`. Claude is the large concentric pair when it has a 5-hour and a 7-day window. Other providers are one ring, preferring the 5-hour window and otherwise the fullest window. A balance with no cap shows the dollar amount instead of a fake percentage.
