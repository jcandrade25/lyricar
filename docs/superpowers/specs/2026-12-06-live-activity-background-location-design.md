# Live Activity updates while locked: a location session next to the keep-alive

Date: 2026-12-06. Approved by Juan in the session ("Probar con ubicación").

## Problem

In the car (iPhone 18 Pro, iOS 27.2.1, wireless CarPlay) the Live Activity on the CarPlay
dashboard only followed the song while the phone was unlocked with Lyricar in front. Locked,
it kept the line it had.

Evidence:

- `Documents/diagnostics.log` from the drive: the process stayed alive while locked and polled
  Spotify every 3 s with `playing=true` (for example 20:33 to 20:37, 82 polls). The keep-alive
  worked, including its restart after the CarPlay route change.
- A system log captured over USB at home, phone locked, music playing: liveactivitiesd refused
  67 of 67 background updates with "Process is only playing background media so is forbidden
  to update activity", and accepted every update sent from the foreground (8 of 8).
- Apple has done this on purpose since iOS 16 (developer forum threads 716458, 717701, 748569).
  Push updates from a server are the only supported route. Forum posts report that updates
  from a process with background location or Picture in Picture get through.

## Approaches

1. **A location session next to the keep-alive (chosen).** The log line says *only* playing
   background media, so a second background reason should change the answer. No server, small
   change, one permission prompt. Risk: a 2022 report says location did not help on iOS 16,
   so it needs an on-device check.
2. Push updates through a small server (ActivityKit push, APNs key, Push on the App ID).
   Supported by Apple, but hours of work, and Apple's push budget may still throttle one
   update per lyric line.
3. Leave it: use the app in front.

## Design

- `UIBackgroundModes` gets `location`, with `NSLocationWhenInUseUsageDescription`.
- `LocationKeepAlive` (new): `CLLocationManager` at 3 km accuracy, automatic pausing off,
  background updates on, plus a `CLBackgroundActivitySession` so the When In Use session
  survives leaving the foreground. The position is never read. Every state change goes to
  the diagnostics log.
- `AppModel.updateLiveness` runs it while the keep-alive runs, the Live Activity is on and
  music played in the last 30 minutes. iOS only starts it, and only shows the permission
  prompt, from the foreground, the same rule as requesting a Live Activity.

## Check

`scripts/check_liveactivity_log.py capture.txt` counts liveactivitiesd's answers to Lyricar's
updates in a syslog capture and fails on any refusal. On the 6 Dec capture: 8 permitted,
67 forbidden, FAIL. Done when a capture with the phone locked and music playing shows only
permitted updates.

## Left open

- Widgets on the CarPlay widget page only redraw when the page appears. Not caused by this,
  not addressed here.
- If location is not enough, try navigation accuracy next, then push updates.
