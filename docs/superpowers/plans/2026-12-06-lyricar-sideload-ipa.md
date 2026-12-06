# Sideload IPA Build Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build an unsigned Lyricar IPA on GitHub Actions that iLoader can sign and install with
working widgets and Live Activity, with no Mac.

**Architecture:** A new `LYRICAR_APP_GROUP` build setting lets a build name the App Group the way
iLoader renames it (`group.<bundle ID>.<team ID>`). A manual workflow writes that name from a team
ID secret, builds Release for `iphoneos` with signing off, packs the IPA, and gates the upload on a
standard-library Python check that also runs on the Windows PC before installing.

**Tech Stack:** XcodeGen, Xcode 26 (`macos-26` runner), GitHub Actions, Python 3 standard library
(`zipfile`, `plistlib`, `unittest`), `gh`, iLoader 2.4.3.

**Spec:** `docs/superpowers/specs/2026-12-06-lyricar-carplay-design.md`

## Global Constraints

- English only in code, comments and commit messages; no emoji, no em dash, no en dash (`AGENTS.md`).
- No new dependency: the app stays on Apple frameworks; scripts use the Python standard library only.
- Nothing changes for builds that leave `LYRICAR_APP_GROUP` alone: its default is
  `group.$(LYRICAR_BUNDLE_PREFIX).lyricar`.
- Bundle prefix `io.github.jcandrade25`, derived in the workflow from the repository owner; app
  `io.github.jcandrade25.lyricar`, widget `io.github.jcandrade25.lyricar.widgets`.
- The App Group iLoader creates, which both Info.plists must name: `group.<main bundle ID>.<TEAM_ID>`,
  here `group.io.github.jcandrade25.lyricar.<TEAM_ID>`.
- Secrets `APPLE_TEAM_ID` and `SPOTIFY_CLIENT_ID` live only in the repository's Actions secrets, never
  in a file. Set them from Bash with `gh secret set NAME --body VALUE -R jcandrade25/lyricar` (a value
  piped from PowerShell gets a BOM).
- Runner `macos-26`. Actions pinned to full commit SHAs with the version in a trailing comment, as
  `ci.yml` does: checkout `3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`, upload-artifact
  `cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2`.
- Artifact `Lyricar-ipa` holding `Lyricar.ipa`, kept 3 days.
- Spotify redirect URI: `http://127.0.0.1:3000/spotify/callback`.
- Commits go to `main` of this personal fork (a `workflow_dispatch` workflow must exist on the default
  branch). Subject: short imperative, under about 72 characters, no trailing period, no attribution
  lines. Push with `git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push origin main`.
- Downloading to the PC needs the owner's OK with file name, source and size. iLoader: one sign-in
  attempt at most, stop on any auth error; pause the PC's scheduled Wi-Fi save sync (its lock file)
  during a Wi-Fi install.

## Review Focus

- A Spotify client ID pasted with a space, a newline or capitals: the check reports it instead of
  shipping an app whose sign-in fails. Test: `test_malformed_client_id_is_a_problem` (Task 2).
- A download that is not an IPA (a partial browser download, or the artifact zip from the web UI with
  `Lyricar.ipa` inside): one clear problem line and exit 1, no traceback. Tests:
  `test_not_a_zip_is_a_problem`, `test_artifact_zip_around_ipa_is_reported` (Task 2).
- A run before `APPLE_TEAM_ID` exists: the workflow stops before building and names the secret.
  Check: the first dispatch in Task 3.
- An `upstream` sync that adds an extension: every `PlugIns/*.appex` that names a group must match,
  and an ExtensionKit `Extensions/` folder (iLoader does not rename it, so installd refuses the app)
  is a problem. Tests: `test_every_appex_with_a_group_key_is_checked`,
  `test_extensionkit_folder_is_a_problem` (Task 2).
- A rebuild must update the installed app and keep its Spotify sign-in, so the bundle ID must not
  drift. Test: `test_wrong_bundle_prefix_is_a_problem` (Task 2).

---

### Task 1: `LYRICAR_APP_GROUP` build setting

**Files:**
- Modify: `Config/Base.xcconfig` (the prefix comment, and the new setting before the `#include?` lines)
- Modify: `Config/Local.xcconfig.example` (a commented override)
- Modify: `project.yml` (the `LyricarAppGroup` key and the group entitlement of `Lyricar` and `LyricarWidgets`)
- Modify: `Lyricar/Info.plist`, `LyricarWidgets/Info.plist`, `Lyricar/Lyricar.entitlements`,
  `Lyricar/Lyricar-Device.entitlements`, `LyricarWidgets/LyricarWidgets.entitlements` (committed
  copies that XcodeGen writes; keep them identical to what it would write)

**Interfaces:**
- Produces: build setting `LYRICAR_APP_GROUP`, read by both targets' `LyricarAppGroup` Info.plist key
  and by every `com.apple.security.application-groups` entry.

- [ ] **Step 1: Write the failing check**

```bash
git grep -n -F 'group.$(LYRICAR_BUNDLE_PREFIX).lyricar' -- ':!docs' ':!Config'
```

- [ ] **Step 2: Run it to see it fail**

Expected: 9 lines (4 in `project.yml`, 2 Info.plists, 3 entitlements files).

- [ ] **Step 3: Add the setting and use it everywhere**

In `Config/Base.xcconfig`, after `LYRICAR_BUNDLE_PREFIX = com.example`, with a comment saying that
iLoader signs with a group of its own, `group.<bundle ID>.<team ID>`, and that a sideloaded build
sets that name in `Config/Local.xcconfig`:

```
LYRICAR_APP_GROUP = group.$(LYRICAR_BUNDLE_PREFIX).lyricar
```

Point the prefix comment's App Group mention at `LYRICAR_APP_GROUP`. In `Config/Local.xcconfig.example`
add the commented line `// LYRICAR_APP_GROUP = group.$(LYRICAR_BUNDLE_PREFIX).lyricar.YOURTEAMID`
with a one-line comment. Replace `group.$(LYRICAR_BUNDLE_PREFIX).lyricar` with `$(LYRICAR_APP_GROUP)`
in the 9 places of Step 2.

- [ ] **Step 4: Run the check again**

Expected: Step 1 prints nothing, and
`git grep -c 'LYRICAR_APP_GROUP' -- project.yml Lyricar LyricarWidgets` prints `project.yml:4` and
`:1` for each of the two Info.plists and three entitlements files.

- [ ] **Step 5: Commit and push**

```bash
git add Config/Base.xcconfig Config/Local.xcconfig.example project.yml Lyricar/Info.plist LyricarWidgets/Info.plist Lyricar/Lyricar.entitlements Lyricar/Lyricar-Device.entitlements LyricarWidgets/LyricarWidgets.entitlements
git commit -m "Let a build set the App Group name for sideloading tools"
```

- [ ] **Step 6: Watch upstream's CI on the push**

Run: `gh run list -R jcandrade25/lyricar --workflow ci --limit 1`, then
`gh run watch <id> -R jcandrade25/lyricar --exit-status`.
Expected: both jobs pass (LyricsKit tests, Simulator build with the default group). If no run shows
up within two minutes, the fork's push workflows are still off: `gh workflow enable ci -R jcandrade25/lyricar`
and go on; Task 3's device build compiles the same project, and the next push runs `ci`.

### Task 2: IPA check script

**Files:**
- Create: `scripts/check_ipa.py`
- Test: `scripts/test_check_ipa.py`

**Interfaces:**
- Produces:
  - `check_ipa(ipa: Path, bundle_prefix: str, team_id: str, require_client_id: bool) -> list[str]`:
    every problem found, one sentence each; empty means iLoader can sign and install the IPA and the
    widgets read the group it creates.
  - `main(argv: list[str] | None = None) -> int`, the CLI:
    `python3 scripts/check_ipa.py IPA --bundle-prefix PREFIX --team-id TEAM [--require-client-id]`.
    Prints `problem: <sentence>` per problem and returns 1, or prints the single line
    `ok: <app id>, widget <widget id>, group <group>, Spotify client ID <set|missing>` and returns 0.
- Rules (paths inside the zip; plists may be XML or binary, `plistlib.loads` reads both):
  - `team_id` matches `^[A-Z0-9]{10}$`.
  - `Payload/Lyricar.app/Info.plist`: `CFBundleIdentifier` is `<prefix>.lyricar`, `LyricarAppGroup` is
    `group.<prefix>.lyricar.<team_id>`.
  - `Payload/Lyricar.app/PlugIns/LyricarWidgets.appex/Info.plist` exists, with
    `NSExtension.NSExtensionPointIdentifier` `com.apple.widgetkit-extension`.
  - Every `Payload/Lyricar.app/PlugIns/*.appex`: `CFBundleIdentifier` starts with `<app id>.` (iLoader
    refuses others), and its `LyricarAppGroup`, when present, equals the expected group.
  - The app and every appex contain their `CFBundleExecutable` file.
  - Nothing under `Payload/Lyricar.app/Extensions/`.
  - No string anywhere in those plists contains `$(` (an unresolved build setting).
  - `SpotifyClientID`: empty is a problem only with `--require-client-id`; otherwise it must match
    `^[0-9a-f]{32}$`.
  - These end the check with that one problem: a bad team ID; not a zip
    (`not an IPA (not a zip file)`); a zip with a top-level `*.ipa` and no `Payload/` (the artifact
    zip: say to extract the IPA first, as `gh run download` does); no `Payload/Lyricar.app/Info.plist`.

- [ ] **Step 1: Write the failing tests in `scripts/test_check_ipa.py`**

`unittest`, standard library only. Constants `PREFIX = "io.example"`, `TEAM = "ABCDE12345"`,
`GROUP = "group.io.example.lyricar.ABCDE12345"`, `CLIENT = "0123456789abcdef0123456789abcdef"`.
A helper `make_ipa(path, app=None, widget=None, extra=None, binary=True)` writes a passing IPA (app
plist with the four keys above plus `CFBundleExecutable` `Lyricar`; widget plist with
`io.example.lyricar.widgets`, executable `LyricarWidgets`, `GROUP` and the widgetkit extension point;
both executables as files), applies the dicts as overrides (a value of `None` removes the key;
`widget=False` leaves the appex out) and adds `extra` `{zip path: bytes}` entries. Each test asserts
on `check_ipa(...)` (default `require_client_id=True`):

```python
test_good_ipa_has_no_problems                 # [] for binary and for XML plists
test_group_without_team_suffix_is_a_problem   # app LyricarAppGroup "group.io.example.lyricar": a problem names LyricarAppGroup
test_widget_group_must_match_app_group        # widget group without suffix: a problem names LyricarWidgets.appex
test_missing_widget_extension_is_a_problem    # widget=False: a problem names LyricarWidgets.appex
test_widget_id_outside_app_id_is_a_problem    # widget id "io.other.widgets": a problem names it
test_every_appex_with_a_group_key_is_checked  # extra PlugIns/Controls.appex (id io.example.lyricar.controls, executable present, wrong group): a problem names Controls.appex
test_unresolved_build_setting_is_a_problem    # SpotifyClientID "$(SPOTIFY_CLIENT_ID)": a problem contains "$(SPOTIFY_CLIENT_ID)"
test_client_id_missing_only_fails_when_required  # SpotifyClientID "": one problem naming SpotifyClientID; [] with require_client_id=False
test_malformed_client_id_is_a_problem         # CLIENT + " ", CLIENT.upper(), CLIENT[:-1]: each gives a problem naming SpotifyClientID
test_extensionkit_folder_is_a_problem         # extra Payload/Lyricar.app/Extensions/Cam.appex/Info.plist: a problem contains "Extensions/"
test_missing_executable_is_a_problem          # app CFBundleExecutable "Missing": a problem names Missing
test_bad_team_id_is_a_problem                 # "abcde12345" and "ABCDE1234": exactly one problem, naming the team ID
test_wrong_bundle_prefix_is_a_problem         # bundle_prefix "io.other": a problem names io.other.lyricar
test_not_a_zip_is_a_problem                   # b"<html>" file: exactly ["not an IPA (not a zip file)"]
test_artifact_zip_around_ipa_is_reported      # zip holding only Lyricar.ipa: exactly one problem, containing "extract"
test_cli_exit_codes                           # main([...]) on the good IPA returns 0, stdout starts "ok: io.example.lyricar"; on a bad one returns 1, stdout has "problem: "
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `python -m unittest discover -s scripts -p "test_*.py" -v` (repo root).
Expected: `ModuleNotFoundError: No module named 'check_ipa'`.

- [ ] **Step 3: Implement `check_ipa` and `main` in `scripts/check_ipa.py`**

`from __future__ import annotations`, `argparse`, a module docstring with the usage line. Collect all
problems in one pass, except the four that end the check (Interfaces).

- [ ] **Step 4: Run the tests to see them pass**

Run: `python -m unittest discover -s scripts -p "test_*.py" -v` and `python -I scripts/check_ipa.py --help`.
Expected: 16 tests OK; the usage line prints.

- [ ] **Step 5: Commit and push**

```bash
git add scripts/check_ipa.py scripts/test_check_ipa.py
git commit -m "Add a check that an unsigned IPA is ready for iLoader"
```

### Task 3: `ipa` workflow

**Files:**
- Create: `.github/workflows/ipa.yml`

**Interfaces:**
- Consumes: `LYRICAR_APP_GROUP` (Task 1); the `check_ipa.py` CLI and its tests (Task 2);
  `lyricar_set NAME VALUE` from `scripts/config.sh`, which writes `Config/Local.xcconfig`.
- Produces: manual workflow `ipa`, artifact `Lyricar-ipa` with `Lyricar.ipa`; reads secrets
  `APPLE_TEAM_ID` (required) and `SPOTIFY_CLIENT_ID`.

- [ ] **Step 1: Write the workflow**

A header comment in `ci.yml`'s style (what it builds and for which tools, the two secrets, the
`group.<bundle ID>.<team ID>` rule). `on: workflow_dispatch`, `permissions: contents: read`, one job
`ipa` on `macos-26`, `timeout-minutes: 45`, job env
`LYRICAR_BUNDLE_PREFIX: io.github.${{ github.repository_owner }}`. Steps in order:

1. Checkout (pinned, `persist-credentials: false`).
2. `python3 -m unittest discover -s scripts -p 'test_*.py'`.
3. `brew install xcodegen`.
4. Local configuration, with both secrets in the step's `env`:

   ```sh
   : "${APPLE_TEAM_ID:?Set the APPLE_TEAM_ID repository secret}"
   . scripts/config.sh
   lyricar_set LYRICAR_BUNDLE_PREFIX "$LYRICAR_BUNDLE_PREFIX"
   lyricar_set SPOTIFY_CLIENT_ID "$SPOTIFY_CLIENT_ID"
   lyricar_set LYRICAR_APP_GROUP 'group.$(LYRICAR_BUNDLE_PREFIX).lyricar.'"$APPLE_TEAM_ID"
   ```

   plus `echo "::warning::..."` saying the app cannot sign in to Spotify when `SPOTIFY_CLIENT_ID` is empty.
5. `xcodegen generate`.
6. `xcodebuild -project Lyricar.xcodeproj -scheme Lyricar -sdk iphoneos -destination 'generic/platform=iOS' -configuration Release -derivedDataPath build CODE_SIGNING_ALLOWED=NO build`.
7. Copy `build/Build/Products/Release-iphoneos/Lyricar.app` into `out/Payload/`, then
   `zip -qry Lyricar.ipa Payload` inside `out`.
8. `python3 scripts/check_ipa.py out/Lyricar.ipa --bundle-prefix "$LYRICAR_BUNDLE_PREFIX" --team-id "$APPLE_TEAM_ID"`,
   with `--require-client-id` added when `SPOTIFY_CLIENT_ID` is set (both secrets in the step's `env`).
9. Upload `out/Lyricar.ipa` as `Lyricar-ipa`, `retention-days: 3`, `if-no-files-found: error`.

- [ ] **Step 2: Commit and push**

```bash
git add .github/workflows/ipa.yml
git commit -m "Add a manual workflow that builds an unsigned IPA for sideloading"
```

- [ ] **Step 3: Run it without secrets to see it fail**

Run: `gh workflow run ipa -R jcandrade25/lyricar`, find the run with
`gh run list -R jcandrade25/lyricar --workflow ipa --limit 1 --json databaseId --jq '.[0].databaseId'`,
then `gh run watch <id> -R jcandrade25/lyricar --exit-status`.
Expected: the unit tests pass, then the run fails at the configuration step with
`Set the APPLE_TEAM_ID repository secret`.

- [ ] **Step 4: Set the team ID secret**

From Bash: `gh secret set APPLE_TEAM_ID --body <TEAM_ID> -R jcandrade25/lyricar`, with the
10-character team ID iLoader signs with (the last part of the bundle IDs of the apps it installed).

- [ ] **Step 5: Run it again to see it pass**

Same commands as Step 3. Expected: success; the check prints
`ok: io.github.jcandrade25.lyricar, widget io.github.jcandrade25.lyricar.widgets, group group.io.github.jcandrade25.lyricar.***, Spotify client ID missing`
(the log masks the secret) with the client ID warning, and
`gh api repos/jcandrade25/lyricar/actions/runs/<id>/artifacts --jq '.artifacts[] | "\(.name) \(.size_in_bytes)"'`
lists `Lyricar-ipa`. If the Release device build fails, read `gh run view <id> --log-failed -R jcandrade25/lyricar`
and fix the cause in the smallest place, saying why in the commit.

### Task 4: Spotify client ID and the build to install

**Interfaces:**
- Consumes: workflow `ipa` (Task 3).
- Produces: secret `SPOTIFY_CLIENT_ID`; a passing run whose artifact is the one to install.

- [ ] **Step 1: The owner creates the Spotify app**

At developer.spotify.com/dashboard, with their own account (they accept Spotify's terms): a new app
using the Web API, redirect URI `http://127.0.0.1:3000/spotify/callback`; in its User Management, their
own Spotify account. They send the Client ID.

- [ ] **Step 2: Check and store it**

From Bash: `printf %s "$ID" | grep -Eq '^[0-9a-f]{32}$'` must succeed, then
`gh secret set SPOTIFY_CLIENT_ID --body "$ID" -R jcandrade25/lyricar`.

- [ ] **Step 3: Build**

Dispatch and watch as in Task 3. Expected: success; the check line ends `Spotify client ID set`; no warning.

### Task 5: Install with iLoader, then check on the phone and in the car

**Interfaces:**
- Consumes: the `Lyricar-ipa` artifact of Task 4's run; the `check_ipa.py` CLI.

- [ ] **Step 1: Download, with the owner's OK**

Ask with the file name, the source (that run's artifact) and its size from the artifacts API. On yes:
`gh run download <id> -R jcandrade25/lyricar -n Lyricar-ipa -D <owner's verified-IPA folder>/lyricar-0.1.0-<short sha>`.

- [ ] **Step 2: Check it on the PC**

Run: `python -I scripts/check_ipa.py <that folder>/Lyricar.ipa --bundle-prefix io.github.jcandrade25 --team-id <TEAM_ID> --require-client-id`.
Expected: `ok: ...` ending `Spotify client ID set`.

- [ ] **Step 3: Install it as its own app**

iLoader, Import IPA (not into LiveContainer, where widgets do not run), over USB or Wi-Fi with the
save sync paused. If iLoader asks how to treat extensions, register each one. One sign-in attempt at
most; the owner types any 2FA code. Expected: `InstallComplete` in iLoader's log, and the phone lists
Lyricar.

- [ ] **Step 4: Phone check (owner)**

Open Lyricar, sign in to Spotify, play a song: the lyrics follow it. Add the Lyric Line widget to the
Home Screen: it shows the current line, which proves the App Group before the car.

- [ ] **Step 5: Car check (owner)**

Settings, General, CarPlay, the car, Widgets: add Lyric Line (or Karaoke) to a stack with Smart Rotate
off. Note whether the widget page shows the lyrics and whether the Dashboard shows the Live Activity on
the 7-inch display.
