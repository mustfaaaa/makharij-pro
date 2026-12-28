#!/bin/bash
# On Codemagic's Mac: opens the app, then the tour of its screens, in an iPhone
# simulator, and leaves pictures and a video of both in build/iphone.
#   tool/iphone_pictures.sh <the app> <the tour>
set -euo pipefail
APP="$1"; TOUR="$2"; ID=com.makharijpro.frontend; OUT=build/iphone
mkdir -p "$OUT"

PHONE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" not in runtime:
        continue
    version = [int(n) for n in runtime.split(".iOS-")[1].split("-")]
    found += [(version, "Pro" not in d["name"], d["name"], d["udid"]) for d in devices if d["name"].startswith("iPhone")]
best = max(found)
print(best[2], best[0], file=sys.stderr)
print(best[3])')
xcrun simctl boot "$PHONE" || true
xcrun simctl bootstatus "$PHONE" -b

xcrun simctl io "$PHONE" recordVideo --codec=h264 --force "$OUT/iphone.mp4" &
VIDEO=$!
trap 'kill -INT $VIDEO 2>/dev/null || true; wait $VIDEO 2>/dev/null || true; xcrun simctl shutdown "$PHONE" || true' EXIT

# The real app, as someone who has just installed it sees it.
xcrun simctl install "$PHONE" "$APP"
xcrun simctl launch "$PHONE" $ID
for at in 1 2 3; do
  sleep 6
  xcrun simctl io "$PHONE" screenshot "$OUT/00-real-app-$at.png"
done
# It is still running, and did not crash at the start.
xcrun simctl spawn "$PHONE" launchctl list | grep $ID | tee "$OUT/still-running.txt" || echo "NOT RUNNING" | tee "$OUT/still-running.txt"
xcrun simctl terminate "$PHONE" $ID || true

xcrun simctl uninstall "$PHONE" $ID
xcrun simctl install "$PHONE" "$TOUR"
xcrun simctl launch "$PHONE" $ID
SIGN="$(xcrun simctl get_app_container "$PHONE" $ID data)/tmp/tour.txt"
last=""
for _ in $(seq 400); do
  now=$(cat "$SIGN" 2>/dev/null || true)
  if [ -n "$now" ] && [ "$now" != "$last" ]; then
    [ "$now" = done ] && break
    xcrun simctl io "$PHONE" screenshot "$OUT/$now.png"
    last="$now"
  fi
  sleep 0.5
done
ls -la "$OUT"
[ "$now" = done ]
