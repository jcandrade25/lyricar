"""Tests for check_ipa.py. Run from the repository root:

    python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import contextlib
import io
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path

from check_ipa import check_ipa, main

PREFIX = "io.example"
TEAM = "ABCDE12345"
GROUP = "group.io.example.lyricar.ABCDE12345"
CLIENT = "0123456789abcdef0123456789abcdef"
APP_DIR = "Payload/Lyricar.app/"
WIDGET_DIR = APP_DIR + "PlugIns/LyricarWidgets.appex/"


def _override(base, changes):
    plist = dict(base)
    for key, value in (changes or {}).items():
        if value is None:
            plist.pop(key, None)
        else:
            plist[key] = value
    return plist


def make_ipa(path, app=None, widget=None, extra=None, binary=True):
    """Writes an IPA that passes the check, with the app and widget plists changed by the dicts
    given (a value of None removes the key; widget=False leaves the widget extension out) and the
    extra {zip path: bytes} entries added. Returns the path."""
    fmt = plistlib.FMT_BINARY if binary else plistlib.FMT_XML
    app_plist = _override(
        {
            "CFBundleIdentifier": "io.example.lyricar",
            "CFBundleExecutable": "Lyricar",
            "LyricarAppGroup": GROUP,
            "SpotifyClientID": CLIENT,
            "CFBundleURLTypes": [{"CFBundleURLName": "io.example.lyricar.spotify"}],
        },
        app,
    )
    with zipfile.ZipFile(path, "w") as ipa:
        ipa.writestr(APP_DIR + "Info.plist", plistlib.dumps(app_plist, fmt=fmt))
        ipa.writestr(APP_DIR + "Lyricar", b"app binary")
        if widget is not False:
            widget_plist = _override(
                {
                    "CFBundleIdentifier": "io.example.lyricar.widgets",
                    "CFBundleExecutable": "LyricarWidgets",
                    "LyricarAppGroup": GROUP,
                    "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
                },
                widget,
            )
            ipa.writestr(WIDGET_DIR + "Info.plist", plistlib.dumps(widget_plist, fmt=fmt))
            ipa.writestr(WIDGET_DIR + "LyricarWidgets", b"widget binary")
        for name, data in (extra or {}).items():
            ipa.writestr(name, data)
    return path


class CheckIpaTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tmp = Path(temp.name)

    def problems(self, require_client_id=True, **ipa):
        return check_ipa(make_ipa(self.tmp / "Lyricar.ipa", **ipa), PREFIX, TEAM, require_client_id)

    def assertProblem(self, problems, *texts):
        """At least one problem contains every text given."""
        self.assertTrue(
            any(all(text in problem for text in texts) for problem in problems),
            f"no problem contains {texts}: {problems}",
        )

    def test_good_ipa_has_no_problems(self):
        self.assertEqual(self.problems(), [])
        self.assertEqual(self.problems(binary=False), [])

    def test_group_without_team_suffix_is_a_problem(self):
        problems = self.problems(app={"LyricarAppGroup": "group.io.example.lyricar"})
        self.assertProblem(problems, APP_DIR + "Info.plist", "LyricarAppGroup", GROUP)

    def test_widget_group_must_match_app_group(self):
        problems = self.problems(widget={"LyricarAppGroup": "group.io.example.lyricar"})
        self.assertProblem(problems, WIDGET_DIR + "Info.plist", "LyricarAppGroup", GROUP)

    def test_missing_widget_extension_is_a_problem(self):
        self.assertProblem(self.problems(widget=False), "LyricarWidgets.appex")

    def test_widget_id_outside_app_id_is_a_problem(self):
        problems = self.problems(widget={"CFBundleIdentifier": "io.other.widgets"})
        self.assertProblem(problems, "io.other.widgets")

    def test_every_appex_with_a_group_key_is_checked(self):
        controls = APP_DIR + "PlugIns/Controls.appex/"
        extra = {
            controls + "Info.plist": plistlib.dumps(
                {
                    "CFBundleIdentifier": "io.example.lyricar.controls",
                    "CFBundleExecutable": "Controls",
                    "LyricarAppGroup": "group.io.example.lyricar",
                }
            ),
            controls + "Controls": b"controls binary",
        }
        self.assertProblem(self.problems(extra=extra), "Controls.appex", "LyricarAppGroup")

    def test_unresolved_build_setting_is_a_problem(self):
        nested = {"CFBundleURLTypes": [{"CFBundleURLName": "$(LYRICAR_BUNDLE_PREFIX).lyricar.spotify"}]}
        with self.subTest(bundle="app"):
            self.assertProblem(self.problems(app=nested), APP_DIR + "Info.plist", "$(LYRICAR_BUNDLE_PREFIX)")
        with self.subTest(bundle="widget"):
            problems = self.problems(widget={"CFBundleDisplayName": "$(PRODUCT_NAME)"})
            self.assertProblem(problems, WIDGET_DIR + "Info.plist", "$(PRODUCT_NAME)")

    def test_client_id_missing_only_fails_when_required(self):
        for missing in ("", None):
            with self.subTest(value=missing):
                problems = self.problems(app={"SpotifyClientID": missing})
                self.assertEqual(len(problems), 1, problems)
                self.assertIn("SpotifyClientID", problems[0])
                self.assertEqual(self.problems(require_client_id=False, app={"SpotifyClientID": missing}), [])

    def test_malformed_client_id_is_a_problem(self):
        for value in (CLIENT + " ", CLIENT.upper(), CLIENT[:-1]):
            with self.subTest(value=value):
                self.assertProblem(self.problems(app={"SpotifyClientID": value}), "SpotifyClientID")

    def test_extensionkit_folder_is_a_problem(self):
        extra = {APP_DIR + "Extensions/Cam.appex/Info.plist": plistlib.dumps({"CFBundleIdentifier": "x"})}
        self.assertProblem(self.problems(extra=extra), "Extensions/")

    def test_missing_executable_is_a_problem(self):
        with self.subTest(bundle="app"):
            self.assertProblem(self.problems(app={"CFBundleExecutable": "Missing"}), "Missing")
        with self.subTest(bundle="widget"):
            self.assertProblem(self.problems(widget={"CFBundleExecutable": "MissingWidget"}), "MissingWidget")

    def test_missing_font_is_a_problem(self):
        fonts = {"UIAppFonts": ["LyricarStep.ttf"]}
        for bundle, folder in (("app", APP_DIR), ("widget", WIDGET_DIR)):
            with self.subTest(bundle=bundle):
                self.assertProblem(self.problems(**{bundle: fonts}), folder + "Info.plist", "LyricarStep.ttf")
                self.assertEqual(self.problems(**{bundle: fonts}, extra={folder + "LyricarStep.ttf": b"font"}), [])

    def test_bad_team_id_is_a_problem(self):
        ipa = make_ipa(self.tmp / "Lyricar.ipa")
        for team in ("abcde12345", "ABCDE1234"):
            with self.subTest(team=team):
                problems = check_ipa(ipa, PREFIX, team, True)
                self.assertEqual(len(problems), 1, problems)
                self.assertIn("team ID", problems[0])

    def test_wrong_bundle_prefix_is_a_problem(self):
        problems = check_ipa(make_ipa(self.tmp / "Lyricar.ipa"), "io.other", TEAM, True)
        self.assertProblem(problems, APP_DIR + "Info.plist", "CFBundleIdentifier", "io.other.lyricar")

    def test_missing_file_is_a_problem(self):
        problems = check_ipa(self.tmp / "nowhere.ipa", PREFIX, TEAM, True)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("nowhere.ipa", problems[0])

    def test_not_a_zip_is_a_problem(self):
        page = self.tmp / "Lyricar.ipa"
        page.write_bytes(b"<html>")
        problems = check_ipa(page, PREFIX, TEAM, True)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("not a zip", problems[0])

    def test_artifact_zip_around_ipa_is_reported(self):
        inner = make_ipa(self.tmp / "Lyricar.ipa")
        outer = self.tmp / "Lyricar-ipa.zip"
        with zipfile.ZipFile(outer, "w") as artifact:
            artifact.write(inner, "Lyricar.ipa")
        problems = check_ipa(outer, PREFIX, TEAM, True)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("extract", problems[0])

    def test_cli_exit_codes(self):
        def run(*argv):
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                code = main([*argv, "--bundle-prefix", PREFIX, "--team-id", TEAM])
            return code, out.getvalue()

        good = make_ipa(self.tmp / "good.ipa")
        self.assertEqual(
            run(str(good), "--require-client-id"),
            (0, "ok: io.example.lyricar, widget io.example.lyricar.widgets, "
                "group group.io.example.lyricar.ABCDE12345, Spotify client ID set\n"),
        )
        no_client = make_ipa(self.tmp / "no-client.ipa", app={"SpotifyClientID": ""})
        code, out = run(str(no_client))
        self.assertEqual(code, 0)
        self.assertTrue(out.endswith("Spotify client ID missing\n"), out)
        bad = make_ipa(self.tmp / "bad.ipa", widget=False)
        code, out = run(str(bad))
        self.assertEqual(code, 1)
        self.assertTrue(out.startswith("problem: "), out)


if __name__ == "__main__":
    unittest.main()
