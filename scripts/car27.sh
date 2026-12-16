#!/bin/bash
# Throwaway: the card on the CarPlay dashboard of iOS 27.2, where Xcode has no CarPlay menu any more.
# The yellow clock is the music time. usage: car27.sh <out folder>. Each command has a limit.
set -u
OUT="$1"; mkdir -p "$OUT"
APP=build/Build/Products/Debug-iphonesimulator/Lyricar.app
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
DEV=$(xcode-select -p)
say() { echo "$(date +%H:%M:%S) $*"; }
most() { python3 -c 'import os, signal, sys; signal.alarm(int(sys.argv[1])); os.execvp(sys.argv[2], sys.argv[2:])' "$@"; }
sim() { most 40 xcrun simctl spawn "$UDID" "$@"; }
shot() {
  local file; file="$OUT/$(date +%H%M%S)-$2.png"
  most 20 xcrun simctl io "$UDID" screenshot --display="$1" "$file" >/dev/null 2>>"$OUT/shots.txt"
  [ -s "$file" ] || [ "$1" = internal ] || most 20 xcrun simctl io "$UDID" screenshot --display=2 "$file" >/dev/null 2>>"$OUT/shots.txt"
}
long_updates() { cat "$DATA"/Documents/diagnostics*.log 2>/dev/null | grep -c "ACTIVITY update .* [0-9][0-9] lines ahead"; }
DATA=; UDID=
save() {
  kill $(jobs -p) 2>/dev/null
  cp "$DATA"/Documents/diagnostics*.log "$OUT"/ 2>/dev/null
  most 100 xcrun simctl spawn "$UDID" log show --last 25m --info --style compact --predicate 'eventMessage CONTAINS "carplay-dashboard" OR (process == "CarPlay" AND (subsystem == "com.apple.CarPlayApp" OR eventMessage CONTAINS "nsure content")) OR (process == "LyricarWidgets" AND eventMessage BEGINSWITH "Batch")' > "$OUT/carplay.log" 2>&1
  grep -aoE "carplay-dashboard: .*|Ensure content.*|\[Update Prediction\] (Attempt|Preparing).*" "$OUT/carplay.log" | head -60
}
trap save EXIT

UDID=$(xcrun simctl create "Lyricar car" "iPhone 18 Pro" "$(cat build/runtime.txt)") || exit 2
caffeinate -dimsu -t 2400 >/dev/null 2>&1 &
most 300 xcrun simctl boot "$UDID"; most 300 xcrun simctl bootstatus "$UDID" -b | tail -1
most 120 xcrun simctl install "$UDID" "$APP"
most 30 xcrun simctl privacy "$UDID" grant location "$BUNDLE"
most 30 xcrun simctl location "$UDID" set 37.3349,-122.0090
say "the iPhone is on: $(cat build/runtime.txt)"

# No second signature: iOS 27 refuses the library with one, and the linker's is enough.
xcrun -sdk iphonesimulator clang -arch "$(uname -m)" -mios-simulator-version-min=26.0 -dynamiclib \
  -framework Foundation -o build/carplay-dashboard.dylib scripts/carplay-dashboard.m || exit 2
xcrun clang -fobjc-arc -framework Foundation -o build/car27 scripts/car27.m || exit 2
sim launchctl setenv DYLD_INSERT_LIBRARIES "$PWD/build/carplay-dashboard.dylib"

most 30 xcrun simctl io "$UDID" enumerate > "$OUT/screens.txt" 2>&1
grep -nE "Screen ID|Screen Type|Name:|Pixel|Size|Power" "$OUT/screens.txt" | head -40
DESCRIPTION="$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Library/Application Support/Simulator/extended_display.plist"
mkdir -p "$(dirname "$DESCRIPTION")"
plutil -create xml1 "$DESCRIPTION"
plutil -insert stark -bool true "$DESCRIPTION"; plutil -insert hasTouchScreen -bool true "$DESCRIPTION"
plutil -insert width -integer 720 "$DESCRIPTION"; plutil -insert height -integer 480 "$DESCRIPTION"
most 30 xcrun simctl io "$UDID" screenConfig --display=2 power on; say "the car's screen: $?"
build/car27 car "$UDID" "$DEV" > "$OUT/session.txt" 2>&1 &
for _ in $(seq 40); do sleep 1; sim launchctl list 2>/dev/null | grep -q "com.apple.CarPlayWallpaper" && break; done
sim launchctl list 2>/dev/null | grep -iE "carplay|carkit" | cut -c1-110
rm -f "$DESCRIPTION"
sim launchctl unsetenv DYLD_INSERT_LIBRARIES
cat "$OUT/session.txt"; say "the car is connected"
for _ in 1 2 3 4; do sleep 8; shot external start; done
heard() { most 100 xcrun simctl spawn "$UDID" log show --last "$1" --style compact --predicate 'eventMessage CONTAINS "carplay-dashboard"' 2>/dev/null | grep -aoE "carplay-dashboard: .*" | sort | uniq -c | head -40; }
heard 4m; say "the page of the car is chosen"; shot external start

most 60 xcrun simctl launch "$UDID" "$BUNDLE" -LyricarDemo -LyricarDemoSong -LyricarDemoSilence 45 -LyricarLiveActivity -LyricarInCar
DATA=$(most 30 xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
for _ in $(seq 30); do sleep 2; grep -qs "LOCATION first fix" "$DATA"/Documents/diagnostics*.log && break; done
most 30 xcrun simctl launch "$UDID" com.apple.Preferences
say "the card waits for the music, with Settings on the phone"
for _ in $(seq 34); do sleep 1; shot external car; done
SENT=$(long_updates)
for _ in $(seq 65); do sleep 1; [ "$(long_updates)" -gt "$SENT" ] && break; done
sleep 6
most 30 xcrun simctl terminate "$UDID" "$BUNDLE"; say "Lyricar is closed now"
for _ in $(seq 14); do shot external car-alone; sleep 1; done
say done
