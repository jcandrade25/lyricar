"""Tests for check_liveactivity_log.py. Run from the repository root:

    python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import contextlib
import io
import tempfile
import unittest
from pathlib import Path

from check_liveactivity_log import main, scan

APP = "2026-12-06 21:01:20.067065 Lyricar{Lyricar}[379] <NOTICE>: RTT 128 [io.example.lyricar][sync]"
WIDGETS = "2026-12-06 21:01:21.000000 LyricarWidgets{WidgetKit}[926] <DEBUG>: rendering [com.apple.widgetkit][render]"
FOREGROUND = (
    "2026-12-06 21:02:06.661998 liveactivitiesd{SessionCore}[142] <NOTICE>: "
    "Foreground process is permitted to update activity: 379 [com.apple.activitykit][xpc]"
)
MEDIA_ONLY = (
    "2026-12-06 21:02:21.575001 liveactivitiesd{SessionCore}[142] <ERROR>: "
    "Process is only playing background media so is forbidden to update activity: 379 [com.apple.activitykit][xpc]"
)
CLIENT_REFUSED = (
    "2026-12-06 21:02:21.575100 liveactivitiesd{SessionCore}[142] <ERROR>: "
    "Client is not permitted to update activity [com.apple.activitykit][activityClient]"
)
NAVIGATION = (
    "2026-12-06 21:03:00.100000 liveactivitiesd{SessionCore}[142] <NOTICE>: "
    "Process looks like a navigation app and can update activity: 379 [com.apple.activitykit][xpc]"
)


def colored(line):
    """The same line as pymobiledevice3 writes it with colors on."""
    date, time, rest = line.split(" ", 2)
    process, rest = rest.split("{", 1)
    subsystem, rest = rest.split("}[", 1)
    pid, rest = rest.split("] <", 1)
    level, message = rest.split(">: ", 1)
    return (
        f"\x1b[32m{date} {time}\x1b[0m \x1b[35m{process}\x1b[0m{{\x1b[35m{subsystem}\x1b[0m}}"
        f"[\x1b[36m{pid}\x1b[0m] <\x1b[31m{level}\x1b[0m>: \x1b[31m{message}\x1b[0m"
    )


def run_main(lines):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "capture.txt"
        path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = main([str(path)])
    return code, out.getvalue()


class ScanTests(unittest.TestCase):
    def test_media_only_refusal_is_forbidden(self):
        report = scan([APP, MEDIA_ONLY])
        self.assertEqual(report.pids, {379})
        self.assertEqual(len(report.forbidden), 1)
        self.assertEqual(report.permitted, [])
        self.assertIn("only playing background media", report.forbidden[0].text)
        self.assertEqual(report.forbidden[0].time, "21:02:21.575001")

    def test_foreground_update_is_permitted(self):
        report = scan([APP, FOREGROUND])
        self.assertEqual(len(report.permitted), 1)
        self.assertEqual(report.forbidden, [])

    def test_navigation_wording_counts_as_permitted(self):
        report = scan([APP, NAVIGATION])
        self.assertEqual(len(report.permitted), 1)

    def test_decisions_for_other_processes_are_ignored(self):
        other = MEDIA_ONLY.replace("activity: 379", "activity: 555")
        report = scan([APP, other])
        self.assertEqual(report.forbidden, [])

    def test_widget_extension_is_not_the_app(self):
        report = scan([WIDGETS, MEDIA_ONLY.replace("activity: 379", "activity: 926")])
        self.assertEqual(report.pids, set())
        self.assertEqual(report.forbidden, [])

    def test_refusal_line_without_a_pid_is_not_counted_twice(self):
        report = scan([APP, MEDIA_ONLY, CLIENT_REFUSED])
        self.assertEqual(len(report.forbidden), 1)

    def test_colors_are_stripped(self):
        report = scan([colored(APP), colored(MEDIA_ONLY), colored(FOREGROUND)])
        self.assertEqual(report.pids, {379})
        self.assertEqual(len(report.forbidden), 1)
        self.assertEqual(len(report.permitted), 1)

    def test_decision_before_the_first_app_line_still_counts(self):
        report = scan([MEDIA_ONLY, APP])
        self.assertEqual(len(report.forbidden), 1)


class MainTests(unittest.TestCase):
    def test_any_forbidden_update_fails(self):
        code, out = run_main([APP, FOREGROUND, MEDIA_ONLY])
        self.assertEqual(code, 1)
        self.assertIn("forbidden: 1", out)
        self.assertIn("permitted: 1", out)

    def test_only_permitted_updates_pass(self):
        code, out = run_main([APP, FOREGROUND, NAVIGATION])
        self.assertEqual(code, 0)
        self.assertIn("permitted: 2", out)

    def test_no_decisions_fails(self):
        code, out = run_main([APP])
        self.assertEqual(code, 1)
        self.assertIn("no Live Activity update", out)

    def test_no_lyricar_process_fails(self):
        code, out = run_main([WIDGETS])
        self.assertEqual(code, 1)
        self.assertIn("no Lyricar process", out)

    def test_missing_file_fails(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = main(["does-not-exist.txt"])
        self.assertEqual(code, 1)


if __name__ == "__main__":
    unittest.main()
