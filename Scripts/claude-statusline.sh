#!/bin/sh
# Saves Claude Code's status-line JSON for AI Usage Meter.
# Claude Code runs this with the session JSON on stdin and shows stdout.
# Point statusLine.command in ~/.claude/settings.json at this file.
set -eu
out="${HOME}/.usage-meter"
mkdir -p "$out"
tmp="$out/claude.json.tmp"
cat > "$tmp"
mv "$tmp" "$out/claude.json"

if command -v python3 >/dev/null 2>&1; then
  python3 - "$out/claude.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    limits = data.get("rate_limits") or {}
    parts = []
    for key, label in (("five_hour", "5h"), ("seven_day", "7d")):
        window = limits.get(key) or {}
        used = window.get("used_percentage")
        if isinstance(used, (int, float)):
            parts.append("%s %d%%" % (label, round(used)))
    print(" ".join(parts) if parts else "usage")
except Exception:
    print("usage")
PY
else
  echo "usage"
fi
