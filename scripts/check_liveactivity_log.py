#!/usr/bin/env python3
"""Counts how iOS answered Lyricar's Live Activity updates in a device log.

liveactivitiesd decides every update the app sends. On iOS 27 a process in front is
permitted, and a process kept running only by background audio is refused with
"Process is only playing background media so is forbidden to update activity": the
silent-audio keep-alive alone is not enough. A capture taken while the phone is locked
and music plays shows whether the updates get through. On Windows or Linux:

    pymobiledevice3 syslog live -o capture.txt   # play music, open Lyricar, lock the phone
    python3 scripts/check_liveactivity_log.py capture.txt

Exit 0 when Lyricar's updates were permitted and none was refused, 1 otherwise.
Standard library only; the log can be gigabytes, so it is read line by line.
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable

ANSI = re.compile(r"\x1b\[[0-9;]*m")
# "2026-12-06 21:01:20.067065 Lyricar{Lyricar}[379] <NOTICE>: ..." The name must be exactly
# Lyricar: the widget extension runs as LyricarWidgets and never sends activity updates.
APP_LINE = re.compile(r"^\S+ \S+ (?P<name>[^\s{]+)\{[^}]*\}\[(?P<pid>\d+)\]")
DECISION = re.compile(
    r"^\S+ (?P<time>\S+) liveactivitiesd\{[^}]*\}\[\d+\] <\w+>: "
    r"(?P<text>.*?\b(?P<verb>not permitted|forbidden|cannot|permitted|can) (?:to )?update activity)"
    r": (?P<pid>\d+)"
)
REFUSED = {"not permitted", "forbidden", "cannot"}


@dataclass
class Decision:
    time: str
    pid: int
    text: str


@dataclass
class Report:
    pids: set[int] = field(default_factory=set)
    permitted: list[Decision] = field(default_factory=list)
    forbidden: list[Decision] = field(default_factory=list)


def scan(lines: Iterable[str], process: str = "Lyricar") -> Report:
    """Lyricar's process IDs and every permit or refusal liveactivitiesd logged for them.
    Lines with no PID ("Client is not permitted to update activity") repeat a decision
    already counted and are skipped."""
    pids: set[int] = set()
    decisions: list[tuple[bool, Decision]] = []
    for raw in lines:
        line = ANSI.sub("", raw)
        decision = DECISION.match(line)
        if decision:
            refused = decision["verb"] in REFUSED
            decisions.append((refused, Decision(decision["time"], int(decision["pid"]), decision["text"])))
            continue
        app = APP_LINE.match(line)
        if app and app["name"] == process:
            pids.add(int(app["pid"]))
    # Filtered at the end: a decision can be logged before the app's first line of its own.
    report = Report(pids=pids)
    for refused, item in decisions:
        if item.pid in pids:
            (report.forbidden if refused else report.permitted).append(item)
    return report


def _reasons(decisions: list[Decision]) -> str:
    counts = Counter(item.text for item in decisions)
    return "; ".join(f"{text}: {count}" for text, count in counts.most_common())


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Count iOS's answers to Lyricar's Live Activity updates in a syslog capture.")
    parser.add_argument("capture", type=Path, help="pymobiledevice3 syslog live output (colors are fine)")
    args = parser.parse_args(argv)
    try:
        with args.capture.open(encoding="utf-8", errors="replace") as handle:
            report = scan(handle)
    except OSError as error:
        print(f"FAIL: cannot read {args.capture}: {error}")
        return 1

    if not report.pids:
        print("FAIL: no Lyricar process in the log (was the app running during the capture?)")
        return 1
    print(f"Lyricar pid(s): {', '.join(str(pid) for pid in sorted(report.pids))}")
    print(f"permitted: {len(report.permitted)}" + (f" ({_reasons(report.permitted)})" if report.permitted else ""))
    print(f"forbidden: {len(report.forbidden)}" + (f" ({_reasons(report.forbidden)})" if report.forbidden else ""))
    if report.forbidden:
        print(f"first forbidden {report.forbidden[0].time}, last forbidden {report.forbidden[-1].time}")
        print("FAIL: iOS refused Lyricar's Live Activity updates")
        return 1
    if not report.permitted:
        print("FAIL: no Live Activity update decision in the log (was the Live Activity on and music playing?)")
        return 1
    print("ok: every Live Activity update was permitted")
    return 0


if __name__ == "__main__":
    sys.exit(main())
