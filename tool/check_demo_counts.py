#!/usr/bin/env python3
"""Check that every demo tile the demo app offers is declared by a demo folder.

Run from anywhere::

    python3 tool/check_demo_counts.py

Exits non-zero when ``tom_flutter_ui_test/lib/main.dart`` offers a tile whose
screen class no demo folder declares (``ORPHAN``), or a demo folder is missing
(``MISSING``), so it can gate a build.

**Where the counts are checked.** The counts table of
``tom_core_samples/tom_flutter_ui_test/README.md`` carries a
``<!-- figure: ... -->`` marker in every cell and in both totals, and
``buildkit :check`` (rule ``docs.figures``) recounts them from ``lib/``: screens
per folder as the distinct ``Demo`` classes it declares, tiles per folder as the
``screen:`` arguments of ``main.dart`` among them. A tile that no folder declares
is counted in no row, so the marker cannot see it; that is this script's part.

**Why the counts are checked at all.** Three separate defects were filed against
this one number, each repaired by restating a number nothing checked. A demo can
be *counted* two ways that are both correct: ``demo_21_resource_resolution.dart``
is one screen listed on two tabs, so the app declares 59 screens and offers 60
tiles, and ``lib/widget_demos/`` holds 28 screens while its tab lists 27. So the
table states both numbers side by side.

**What a screen is.** A top-level class whose name ends in ``Demo``, declared
under one of the three demo folders: the app's own convention. ``lib/forms_demos/``
packs five of them into two files, which is why counting files gets that row
wrong and counting classes does not.

**What a tile is.** A ``screen:`` argument in a ``DemoTile`` in ``lib/main.dart``,
attributed to the folder its class is declared in.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import NamedTuple

from gate_report import report_faults

REPO_ROOT = Path(__file__).resolve().parent.parent
APP = REPO_ROOT / "tom_core_samples" / "tom_flutter_ui_test"

# Group label (the README table's row) -> the lib/ folder it counts.
GROUPS: dict[str, str] = {
    "ACL Demos": "acl_demos",
    "Widget Demos": "widget_demos",
    "Forms/Actions": "forms_demos",
}

SCREEN_CLASS = re.compile(r"^class ([A-Za-z0-9_]*Demo)\b", re.MULTILINE)
TILE_SCREEN = re.compile(r"screen:\s*([A-Za-z0-9_]+)\s*\(")


class Counts(NamedTuple):
    screens: int
    tiles: int


def source_counts() -> tuple[dict[str, Counts], list[str]]:
    """Screens and tiles per group, read from lib/."""
    faults: list[str] = []

    def fault(message: str) -> None:
        # Printed at the point of detection, as the per-document faults are.
        # Collecting these silently made the two source-side branches exit
        # non-zero with nothing on stdout to say why.
        print(message)
        faults.append(message)

    # class name -> group, so a tile can be attributed to where it is declared.
    owner: dict[str, str] = {}
    screens: dict[str, int] = {}
    for label, folder in GROUPS.items():
        directory = APP / "lib" / folder
        if not directory.is_dir():
            fault(f"MISSING    lib/{folder} does not exist")
            screens[label] = 0
            continue
        names: set[str] = set()
        for path in sorted(directory.rglob("*.dart")):
            names.update(SCREEN_CLASS.findall(path.read_text(encoding="utf-8")))
        for name in names:
            owner[name] = label
        screens[label] = len(names)

    main = APP / "lib" / "main.dart"
    tiles: dict[str, int] = {label: 0 for label in GROUPS}
    for name in TILE_SCREEN.findall(main.read_text(encoding="utf-8")):
        label = owner.get(name)
        if label is None:
            fault(f"ORPHAN     main.dart offers {name} but no demo folder declares it")
            continue
        tiles[label] += 1

    return {label: Counts(screens[label], tiles[label]) for label in GROUPS}, faults


def main() -> int:
    actual, faults = source_counts()

    total = Counts(
        sum(c.screens for c in actual.values()), sum(c.tiles for c in actual.values())
    )
    print()
    print(f"demo screens declared : {total.screens}")
    print(f"demo tiles offered    : {total.tiles}")
    print(f"faults                : {len(faults)}")
    return report_faults(len(faults))


if __name__ == "__main__":
    sys.exit(main())
