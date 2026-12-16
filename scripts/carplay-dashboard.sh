#!/bin/bash
# Lyricar's Live Activity on the CarPlay dashboard, without a car: an iPhone in the Simulator,
# its CarPlay screen at 800x480 (a small car screen), the demo song and the phone locked. Takes
# pictures of both screens, and fails when no card comes up, when it does not follow the song or
# when it stops as soon as Lyricar is closed: between updates the card has to move on by itself.
# Nothing to click, but the Mac's pointer moves by itself while it runs.
#
#   xcodegen generate
#   xcodebuild build -project Lyricar.xcodeproj -scheme Lyricar \
#     -destination 'generic/platform=iOS Simulator' -derivedDataPath build
#   scripts/carplay-dashboard.sh [out folder]      # build/carplay by default
#
# The terminal needs permission to control the Mac (System Settings, Privacy & Security,
# Accessibility). Without a Mac, .github/workflows/carplay.yml runs it on GitHub, the only
# place where it has run so far: macOS 26 on Intel, Xcode 26.
set -u
cd "$(dirname "$0")/.." || exit 2
OUT="${1:-build/carplay}"
APP=build/Build/Products/Debug-iphonesimulator/Lyricar.app
[ -d "$APP" ] || { echo "No build in $APP: build it first, as the top of this script says" >&2; exit 2; }
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
mkdir -p "$OUT"

say() { echo "$(date +%H:%M:%S) $*"; }
fail() { say "$*"; exit 1; }
sim() { xcrun simctl spawn "$UDID" "$@"; }
menu() { # an item of the Simulator's menus, outermost menu first
  local path="menu bar item \"$1\" of menu bar 1"; shift
  while [ $# -gt 1 ]; do path="menu item \"$1\" of menu 1 of $path"; shift; done
  osascript -e 'tell application "Simulator" to activate' -e 'delay 1' \
    -e "tell application \"System Events\" to tell process \"Simulator\" to click menu item \"$1\" of menu 1 of $path" >/dev/null
}
shot() { # external (the car) or internal (the phone), and a name; prints the file
  local file; file="$OUT/$(date +%H%M%S)-$2.png"
  xcrun simctl io "$UDID" screenshot --display="$1" "$file" >/dev/null 2>&1
  echo "$file"
}
lit() { [ "$(stat -f %z "$1" 2>/dev/null || echo 0)" -gt 100000 ]; } # a black screen is a small file
changed() { # whether the widgets of the car's screen look different in the second picture
  sips -s format bmp "$1" --out "$OUT/before.bmp" >/dev/null 2>&1
  sips -s format bmp "$2" --out "$OUT/after.bmp" >/dev/null 2>&1
  python3 scripts/carplay_card.py "$OUT/before.bmp" "$OUT/after.bmp" >/dev/null 2>&1
}
tap() { # a point of the car's screen, in its own 800x480 pixels; the window adds a margin
  local frame X Y W H
  frame=$(osascript -e 'tell application "Simulator" to activate' -e 'delay 1' \
    -e 'tell application "System Events" to tell process "Simulator"' \
    -e 'set w to first window whose name contains "CarPlay"' -e 'perform action "AXRaise" of w' -e 'delay 1' \
    -e 'set {x, y} to position of w' -e 'set {wd, ht} to size of w' \
    -e 'return (x as text) & " " & (y as text) & " " & (wd as text) & " " & (ht as text)' -e 'end tell')
  read -r X Y W H <<< "$frame"
  osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); function run(a) { const p = { x: Number(a[0]), y: Number(a[1]) }; for (const [t, wait] of [[$.kCGEventMouseMoved, 0.3], [$.kCGEventLeftMouseDown, 0.05], [$.kCGEventLeftMouseUp, 0.3]]) { $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent($(), t, p, $.kCGMouseButtonLeft)); delay(wait) } }' \
    $((X + W / 2 + ($1 - 400) * (W - 54) / 800)) $((Y + H - 19 - (480 - $2) * (W - 54) / 800))
}

on_dashboard() { # whether the page CarPlay went to last is the first one, "today"
  grep -a "current page index changed" "$OUT/carplay.log" | tail -1 | grep -q 'current_page_index=\([0-9]*\), today_page_index=\1,'
}

RUNTIME=$(xcrun simctl list runtimes -j | python3 -c 'import json, sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"][-1])')
UDID=$(xcrun simctl create "Lyricar CarPlay" "iPhone 17 Pro" "$RUNTIME") || exit 2
trap 'kill $(jobs -p) 2>/dev/null; xcrun simctl shutdown "$UDID"; xcrun simctl delete "$UDID"' EXIT
caffeinate -dimsu >/dev/null 2>&1 &
xcrun simctl boot "$UDID" && xcrun simctl bootstatus "$UDID" -b | tail -1
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant location "$BUNDLE"
xcrun simctl location "$UDID" set 37.3349,-122.0090
open -a Simulator --args -CurrentDeviceUDID "$UDID"
say "the iPhone is on"

xcrun -sdk iphonesimulator clang -arch "$(uname -m)" -mios-simulator-version-min=26.0 -dynamiclib \
  -framework Foundation -o build/carplay-dashboard.dylib scripts/carplay-dashboard.m || exit 2
codesign -f -s - build/carplay-dashboard.dylib
sim launchctl setenv DYLD_INSERT_LIBRARIES "$PWD/build/carplay-dashboard.dylib"
# "Batch" is iOS drawing the card: how long it takes is the time from its begin to its end.
sim log stream --level info --style compact --predicate 'eventMessage CONTAINS "carplay-dashboard" OR (process == "CarPlay" AND (subsystem == "com.apple.CarPlayApp" OR eventMessage CONTAINS "nsure content")) OR (process == "LyricarWidgets" AND eventMessage BEGINSWITH "Batch")' > "$OUT/carplay.log" 2>&1 &
sleep 5
pkill -9 -f 'RuntimeRoot/.*/chronod' # iOS starts it again, now with the library
for _ in $(seq 20); do sleep 3; menu I/O "External Displays" CarPlay 2>/dev/null && break; done
for _ in $(seq 60); do sleep 3; START=$(shot external start); lit "$START" && break; done
lit "$START" || fail "the car's screen stayed black"
sim launchctl unsetenv DYLD_INSERT_LIBRARIES
say "the car is connected"

# The button at the foot of the side bar. A press that lasts asks for Siri instead, and a slow Mac
# can make any press last.
for _ in 1 2 3; do
  tap 52 428
  for _ in $(seq 10); do sleep 3; on_dashboard && break 2; done
done
on_dashboard || fail "the dashboard did not open"
# The wallpaper comes up in parts: wait until two pictures are the same.
BEFORE=$(shot external dashboard)
for _ in $(seq 20); do sleep 3; NOW=$(shot external dashboard); changed "$BEFORE" "$NOW" || break; BEFORE="$NOW"; done
say "the dashboard is open"

# The card goes up before the music, as when a drive starts. It is also easier on a slow Mac: CarPlay
# asks for the card twice and then gives up, and every update makes iOS start drawing it again.
xcrun simctl launch "$UDID" "$BUNDLE" -LyricarDemo -LyricarDemoSong -LyricarDemoSilence 90 -LyricarLiveActivity -LyricarInCar
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
for _ in $(seq 30); do sleep 2; grep -qs "LOCATION first fix" "$DATA"/Documents/diagnostics*.log && break; done
shot internal phone-open >/dev/null
menu Device Lock
say "Lyricar waits for the music and the phone is locked"

follows() { # how many times, at most $1, the card changes in $2 pictures
  LINES=0
  for _ in $(seq "$2"); do
    sleep 3; LAST="$NOW"; NOW=$(shot external "$3")
    changed "$LAST" "$NOW" && LINES=$((LINES + 1)) && [ "$LINES" -ge "$1" ] && break
  done
}
long_updates() { # how many updates had ten lines ahead or more; the last one of a song has fewer
  cat "$DATA"/Documents/diagnostics*.log 2>/dev/null | grep -c "ACTIVITY update .* [0-9][0-9] lines ahead"
}

CARD=; WITH=0; ALONE=0
for _ in $(seq 60); do sleep 3; NOW=$(shot external car); changed "$BEFORE" "$NOW" && CARD="$NOW" && break; done
if [ -n "$CARD" ]; then
  say "the card is on the dashboard"
  # A song brings a line every four seconds. A slow Mac takes half a minute to draw an update, and
  # one overtaken by the next never shows, so there the card can stand still for a while.
  follows 5 60 car; WITH=$LINES
  # Right after one of those the card has half a minute of lines or more.
  SENT=$(long_updates)
  for _ in $(seq 120); do sleep 1; [ "$(long_updates)" -gt "$SENT" ] && break; done
  say "Lyricar sent the next lines and is closed now"
  xcrun simctl terminate "$UDID" "$BUNDLE"
  NOW=$(shot external alone)
  follows 3 12 alone; ALONE=$LINES
fi
shot internal phone-locked >/dev/null
cp "$DATA"/Documents/diagnostics*.log "$OUT"/ 2>/dev/null
rm -f "$OUT/before.bmp" "$OUT/after.bmp"
grep -aoE "carplay-dashboard: .*|Ensure content.*|\[Update Prediction\] (Attempt|Preparing).*" "$OUT/carplay.log"
[ -n "$CARD" ] || fail "no card on the dashboard"
[ "$WITH" -ge 5 ] || fail "the card came up and changed only $WITH times"
[ "$ALONE" -ge 3 ] || fail "with Lyricar closed the card changed only $ALONE times"
say "the card follows the song, also by itself"
