#!/usr/bin/env python3
"""Check that an unsigned Lyricar IPA is ready for iLoader to sign and install with working widgets.

iLoader appends the team ID to every bundle ID and signs the app and its extensions with the App
Group group.<bundle ID>.<team ID>, so the app (and any extension that names one) must carry that
group in its LyricarAppGroup Info.plist key, or the widgets read an empty group.

    python3 scripts/check_ipa.py IPA --bundle-prefix PREFIX --team-id TEAM [--require-client-id]

Prints one "problem: ..." line per problem and exits 1, or a single "ok: ..." line and exits 0.
Standard library only, so it runs on the CI runner and on the PC that installs the IPA.
"""

from __future__ import annotations

import argparse
import plistlib
import re
import sys
import zipfile
from pathlib import Path

APP = "Payload/Lyricar.app/"
WIDGET = APP + "PlugIns/LyricarWidgets.appex/"
TEAM_ID = re.compile(r"[A-Z0-9]{10}")
CLIENT_ID = re.compile(r"[0-9a-f]{32}")


def check_ipa(ipa: Path, bundle_prefix: str, team_id: str, require_client_id: bool) -> list[str]:
    """Return every problem found, one sentence each. An empty list means iLoader can sign and
    install the IPA and the widgets read the App Group it creates."""
    return _inspect(ipa, bundle_prefix, team_id, require_client_id)[0]


def _inspect(ipa: Path, bundle_prefix: str, team_id: str, require_client_id: bool) -> tuple[list[str], dict]:
    """The problems, plus what the ok line reports (app ID, widget ID, group, client ID set)."""
    if not TEAM_ID.fullmatch(team_id):
        return [f"team ID {team_id!r} is not a 10-character Apple team ID (capital letters and digits)"], {}
    ipa = Path(ipa)
    if not ipa.is_file():
        return [f"no file at {ipa}"], {}
    if not zipfile.is_zipfile(ipa):
        return [f"not an IPA (not a zip file): {ipa}"], {}
    with zipfile.ZipFile(ipa) as archive:
        names = set(archive.namelist())
        if not any(name.startswith("Payload/") for name in names) and any(
            name.endswith(".ipa") and "/" not in name for name in names
        ):
            return ["this is the artifact zip around the IPA: extract Lyricar.ipa first (gh run download does)"], {}
        if APP + "Info.plist" not in names:
            return [f"no {APP}Info.plist: not a Lyricar IPA"], {}

        app_id = f"{bundle_prefix}.lyricar"
        group = f"group.{app_id}.{team_id}"
        problems: list[str] = []
        facts = {"app_id": app_id, "group": group, "widget_id": None, "client_id": False}

        app = _read_plist(archive, APP + "Info.plist", problems)
        if app is not None:
            path = APP + "Info.plist"
            _check_bundle(app, APP, path, names, problems)
            if app.get("CFBundleIdentifier") != app_id:
                problems.append(
                    f"{path}: CFBundleIdentifier is {app.get('CFBundleIdentifier')!r}, expected {app_id!r} "
                    "(another ID installs a second app instead of updating this one)"
                )
            if app.get("LyricarAppGroup") != group:
                problems.append(
                    f"{path}: LyricarAppGroup is {app.get('LyricarAppGroup')!r}, expected {group!r}, "
                    "the group iLoader creates"
                )
            client_id = app.get("SpotifyClientID") or ""
            if not client_id:
                if require_client_id:
                    problems.append(f"{path}: SpotifyClientID is empty, so the app cannot sign in to Spotify")
            elif not (isinstance(client_id, str) and CLIENT_ID.fullmatch(client_id)):
                problems.append(f"{path}: SpotifyClientID {client_id!r} is not a 32-character lowercase hex client ID")
            else:
                facts["client_id"] = True

        if WIDGET + "Info.plist" not in names:
            problems.append(f"no {WIDGET}Info.plist: the widget extension is missing")
        for path in sorted(_appex_plists(names)):
            appex = _read_plist(archive, path, problems)
            if appex is None:
                continue
            bundle_dir = path[: -len("Info.plist")]
            _check_bundle(appex, bundle_dir, path, names, problems)
            appex_id = appex.get("CFBundleIdentifier")
            if not (isinstance(appex_id, str) and appex_id.startswith(app_id + ".")):
                problems.append(f"{path}: CFBundleIdentifier {appex_id!r} is not under {app_id!r}, so iLoader refuses the app")
            if "LyricarAppGroup" in appex and appex["LyricarAppGroup"] != group:
                problems.append(f"{path}: LyricarAppGroup is {appex['LyricarAppGroup']!r}, expected {group!r}")
            if bundle_dir == WIDGET:
                facts["widget_id"] = appex_id

        if any(name.startswith(APP + "Extensions/") for name in names):
            problems.append(
                f"{APP}Extensions/ holds ExtensionKit extensions, which iLoader does not rename, so installd refuses the app"
            )
        return problems, facts


def _appex_plists(names: set[str]) -> set[str]:
    """Info.plist of each Payload/Lyricar.app/PlugIns/<name>.appex, not of bundles nested inside them."""
    found = set()
    for name in names:
        parts = name.split("/")
        if len(parts) == 5 and name.startswith(APP + "PlugIns/") and parts[3].endswith(".appex") and parts[4] == "Info.plist":
            found.add(name)
    return found


def _read_plist(archive: zipfile.ZipFile, path: str, problems: list[str]) -> dict | None:
    try:
        plist = plistlib.loads(archive.read(path))
    except Exception as error:  # a damaged or foreign file is a finding, not a crash
        problems.append(f"{path}: cannot read it ({error})")
        return None
    if not isinstance(plist, dict):
        problems.append(f"{path}: not a dictionary plist")
        return None
    return plist


def _check_bundle(plist: dict, bundle_dir: str, path: str, names: set[str], problems: list[str]) -> None:
    """Problems every bundle can have: a missing executable or font and unresolved build settings."""
    executable = plist.get("CFBundleExecutable")
    if not (isinstance(executable, str) and bundle_dir + executable in names):
        problems.append(f"{path}: CFBundleExecutable {executable!r} is not in the bundle")
    for font in plist.get("UIAppFonts", []):
        if bundle_dir + font not in names:  # without LyricarStep.ttf the card in a car shows no line
            problems.append(f"{path}: the font {font!r} is not in the bundle")
    for text in _strings(plist):
        if "$(" in text:
            problems.append(f"{path}: unresolved build setting in {text!r}")


def _strings(value: object):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for item in value.values():
            yield from _strings(item)
    elif isinstance(value, list):
        for item in value:
            yield from _strings(item)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check that an unsigned Lyricar IPA is ready for iLoader.")
    parser.add_argument("ipa", type=Path, help="path to Lyricar.ipa")
    parser.add_argument("--bundle-prefix", required=True, help="LYRICAR_BUNDLE_PREFIX the IPA was built with")
    parser.add_argument("--team-id", required=True, help="team ID iLoader signs with")
    parser.add_argument("--require-client-id", action="store_true", help="an empty SpotifyClientID is a problem")
    args = parser.parse_args(argv)

    problems, facts = _inspect(args.ipa, args.bundle_prefix, args.team_id, args.require_client_id)
    for problem in problems:
        print(f"problem: {problem}")
    if problems:
        return 1
    client = "set" if facts["client_id"] else "missing"
    print(f"ok: {facts['app_id']}, widget {facts['widget_id']}, group {facts['group']}, Spotify client ID {client}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
