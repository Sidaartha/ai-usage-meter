# AI Usage Meter details

Extras that didn't fit in the README.

## Pieces

| Piece | Where | Role |
| --- | --- | --- |
| `AIUsageCore` | `Sources/AIUsageCore` | Models, parsers, snapshot building, thresholds. |
| Mac helper | `Apps/Mac` | Reads sources every 60–120 s (default 90), serves port 8787, advertises `_aiusage._tcp`. |
| iPhone app | `Apps/iOS` | Desk mode, portrait list and detail, settings. |
| Widget | `Apps/Widget` | Small (StandBy) and medium. Reads the App Group cache, or fetches the Mac if App Groups are off. |
| Shared SwiftUI | `Apps/Shared` | Rings, colours, phone-side cache. |

Provider keys and the pairing token live in the macOS Keychain. The phone stores only the pairing token and the Mac's URL.

Needs macOS 14+, iOS 17+, Homebrew. The helper has no Dock icon (`LSUIElement`). Run `swift test` to test the core library.

## Mac menu extras

- **New key** makes a new pairing key; paste it on the phone again.
- **Prevent idle sleep** keeps the phone updating while the Mac display is off. Closing the lid still sleeps the Mac.
- **Start at login** works through `SMAppService`, pointed at the last built app.

## Codex

- With both Codex switches on, the helper prefers the usage API (`GET https://chatgpt.com/backend-api/wham/usage`) and falls back to the logs.
- Windows are named by length: 18000 s (300 min) is `5h`, 604800 s (10080 min) is `7d`.
- The log reader ignores records whose `limit_id` is not `codex`.

## Cursor

Copy `WorkosCursorSessionToken` from the cookies of the cursor.com dashboard and paste it into the menu. The parser reads `individualUsage.plan.totalPercentUsed`, then `apiPercentUsed`, `autoPercentUsed`, or used/limit.

## Claude OAuth

Undocumented `GET https://api.anthropic.com/api/oauth/usage`. `utilization` is on a 0–100 scale; a value strictly between 0 and 1 is treated as a fraction.

## App Group fallback

If signing fails because a free Personal Team can't use App Groups:

1. In `Apps/Shared/FallbackConfig.swift`, set `useAppGroup` to `false`, and set `macBaseURL` and `pairingToken`.
2. Remove the App Groups entitlement from `Apps/iOS/iOS.entitlements` and `Apps/Widget/Widget.entitlements` if signing still fails.
3. Rebuild. The app and widget then each fetch `GET /usage.json` on their own.

Keep `FallbackConfig.appGroupID` the same as the entitlements when App Groups are on.

## JSON for other devices (for example an ESP32)

```sh
curl -sS -H "Authorization: Bearer YOUR_KEY" http://Your-Mac.local:8787/usage.json
```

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
    { "id": "openrouter", "label": "OpenRouter", "credits": { "remaining_usd": 18.4, "limit_usd": 25 } },
    { "id": "xai", "label": "xAI", "error": "timeout" }
  ]
}
```

Times are Unix seconds. Optional keys: `source`, `note`, `unofficial`, `spent_usd`. `GET /health` needs no token and returns `{"ok":true}`. A missing or wrong token gives 401.

## Gauges

Provider colour until the warn threshold, then amber `#FFA928`, then red `#FF4D5E`. Night makes every ring `#FF5A45`. Claude is a concentric pair (5h and 7d); others show one ring, preferring 5h and otherwise the fullest window.

## Night and notifications

From 22:00 to 07:00 Desk mode dims to about 15% brightness and restores it afterwards (at 07:00, leaving landscape, or leaving the app). **Notify near limit** sends a local notification when a window crosses a threshold.

## More troubleshooting

- **Pairing returns 401:** the key doesn't match. Copy it again from the Mac menu; dashes don't matter.
- **curl works on the Mac but the phone fails:** the Mac firewall may block incoming connections, or the URL uses an IP instead of the `.local` name.
- **Claude says "no rate limits yet":** send a message in Claude Code; the limits appear after the first reply on a Pro, Max or similar plan.
- **Changing the port:** edit `port` in `~/.usage-meter/config.json`, restart the helper, and update the phone URL.
