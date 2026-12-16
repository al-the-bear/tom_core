#!/usr/bin/env python3
"""Hold every read of the current time in the framework to the clock.

Run from anywhere::

    python3 tool/check_clock_reads.py              # the report
    python3 tool/check_clock_reads.py --self-test  # plant and require detection

Exits non-zero per [gate_report.report_faults], so ``check_gates.py`` holds the
outstanding number to a baseline.

**What it holds.** A test installation sets, freezes and advances the
framework's clock (tom_basics' ``TomClock.current``, tom_core_kernel's
``TomControllableClock``), and every token expiry, lockout window, cache
lifetime and scheduled window has to move with it. One read of the operating
system's time that bypasses the clock is a place where the test and the
framework disagree about what time it is -- and nothing fails until a test
depends on exactly that place. So ``lib/`` of tom_core_kernel_base,
tom_core_kernel and tom_core_server reads the time only through
``TomClock.current`` (``tomNow``) or, for real time passing, ``TomClock.system``
(``tomSystemNow``); both are in tom_basics, outside these packages.

**What counts as a read.** ``DateTime.now`` -- called or torn off as a
``DateTime Function()`` default -- and ``TZDateTime.now``, package timezone's
own read of the system time. Comment lines are not read; generated
``*.reflection.dart`` files are not either.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

from gate_report import report_faults

REPO_ROOT = Path(__file__).resolve().parent.parent

PACKAGES = ("tom_core_kernel_base", "tom_core_kernel", "tom_core_server")

#: A read of the system time: `DateTime.now` (a call or a tear-off), or
#: package timezone's `TZDateTime.now`.
READ = re.compile(r"\b(?:DateTime|TZDateTime)\.now\b")

COMMENT = re.compile(r"^\s*//")


def sources(package: str) -> list[Path]:
    lib = REPO_ROOT / package / "lib"
    return sorted(
        p for p in lib.rglob("*.dart") if not p.name.endswith(".reflection.dart")
    )


def reads_in(text: str) -> list[tuple[int, str]]:
    """Each line of [text] that reads the system time, numbered from 1."""
    return [
        (number, line.strip())
        for number, line in enumerate(text.splitlines(), start=1)
        if READ.search(line) and not COMMENT.match(line)
    ]


def audit(planted: dict[Path, str] | None = None) -> tuple[list[str], int]:
    """The faults, and the number of files read."""
    faults: list[str] = []
    files = 0
    for package in PACKAGES:
        for path in sources(package):
            files += 1
            text = (planted or {}).get(path) or path.read_text(encoding="utf8")
            for number, line in reads_in(text):
                where = path.relative_to(REPO_ROOT)
                faults.append(f"CLOCK  {where}:{number}  {line[:100]}")
    return faults, files


def self_test() -> int:
    """Plant each kind of read in a real source and require it reported."""
    subject = sources("tom_core_server")[0]
    original = subject.read_text(encoding="utf8")
    baseline, _ = audit()
    failures = 0
    for label, line in (
        ("a call", "final _t = DateTime.now();"),
        ("a tear-off", "final DateTime Function() _c = DateTime.now;"),
        ("timezone's read", "final _z = tz.TZDateTime.now(tz.UTC);"),
    ):
        faults, _ = audit({subject: f"{original}\n{line}\n"})
        hit = len(faults) == len(baseline) + 1
        print(f"{'ok  ' if hit else 'FAIL'} {label} reported when planted")
        failures += 0 if hit else 1
    for label, line in (
        ("a comment", "// DateTime.now() is what the clock replaced"),
        ("the clock", "final _t = tomNow();"),
    ):
        faults, _ = audit({subject: f"{original}\n{line}\n"})
        quiet = len(faults) == len(baseline)
        print(f"{'ok  ' if quiet else 'FAIL'} no fault for {label}")
        failures += 0 if quiet else 1
    return failures


def main(argv: list[str]) -> int:
    if "--self-test" in argv:
        return 1 if self_test() else 0
    faults, files = audit()
    for fault in faults:
        print(fault)
    if "--quiet" not in argv:
        print()
        print(f"files read               : {files}")
        print(f"reads outside the clock  : {len(faults)}")
    return report_faults(len(faults))


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
