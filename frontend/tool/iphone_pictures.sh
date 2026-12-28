#!/bin/bash
# On Codemagic's Mac: opens the app, then the tour of its screens, in an iPhone
# simulator, and leaves pictures and a video of both in build/iphone.
#   tool/iphone_pictures.sh <the app> <the tour>
set -euo pipefail
APP="$1"; TOUR="$2"; ID=com.makharijpro.frontend; OUT=build/iphone
mkdir -p "$OUT"

PHONE=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    # "...iOS-27-1", and for one model only "...iOS-27-1-iPhone19".
    match = re.search(r"\.iOS-(\d+(?:-\d+)*)", runtime)
    if not match:
        continue
    version = [int(n) for n in match.group(1).split("-")]
    found += [(version, "Pro" not in d["name"], d["name"], d["udid"]) for d in devices if d["name"].startswith("iPhone")]
best = max(found)
print(best[2], best[0], file=sys.stderr)
print(best[3])')
xcrun simctl boot "$PHONE" || true
xcrun simctl bootstatus "$PHONE" -b

xcrun simctl io "$PHONE" recordVideo --codec=h264 --force "$OUT/iphone.mp4" &
VIDEO=$!
finish() {
  kill -INT $VIDEO 2>/dev/null || true
  # It needs a moment to write the end of the file, but must not hold up the build.
  for _ in $(seq 40); do kill -0 $VIDEO 2>/dev/null || break; sleep 0.5; done
  kill -TERM $VIDEO 2>/dev/null || true
  xcrun simctl shutdown "$PHONE" || true
}
trap finish EXIT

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
rm -f /tmp/tour.txt
xcrun simctl install "$PHONE" "$TOUR"
xcrun simctl launch "$PHONE" $ID
DATA=$(xcrun simctl get_app_container "$PHONE" $ID data)
last=""
for _ in $(seq 400); do
  now=$(cat "$DATA/tmp/tour.txt" 2>/dev/null || cat /tmp/tour.txt 2>/dev/null || true)
  if [ -n "$now" ] && [ "$now" != "$last" ]; then
    [ "$now" = done ] && break
    xcrun simctl io "$PHONE" screenshot "$OUT/$now.png"
    last="$now"
  fi
  sleep 0.5
done
ls -la "$OUT"
[ "$now" = done ]
