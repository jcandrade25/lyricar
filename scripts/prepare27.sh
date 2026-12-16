#!/bin/bash
# Throwaway: marks the app as built with the SDK of iOS 26, like the one on the phone, and finds the runtime.
set -u
APP=build/Build/Products/Debug-iphonesimulator/Lyricar.app
for bin in "$APP/Lyricar" "$APP"/*.dylib "$APP"/PlugIns/*.appex/LyricarWidgets "$APP"/PlugIns/*.appex/*.dylib; do
  [ -f "$bin" ] || continue
  xcrun vtool -set-build-version iossim 26.0 26.5 -replace -output "$bin.new" "$bin" && mv "$bin.new" "$bin" && chmod +x "$bin"
  echo "$(basename "$bin"): $(xcrun vtool -show-build "$bin" | grep -E 'platform|minos|sdk' | tr -s ' \n' ' ')"
  codesign -f -s - "$bin"
done
for bundle in "$APP"/PlugIns/*.appex "$APP"; do codesign -f -s - "$bundle"; done
xcrun simctl list runtimes -j | python3 -c 'import json, sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS" and any(d["name"] == "iPhone 18 Pro" for d in r.get("supportedDeviceTypes", []))][-1])' > build/runtime.txt
cat build/runtime.txt
