"""The trees the gates in this folder read: `tom_core` and `tom_core_extensions`.

Imported by the gates; it gates nothing itself.

**Why two roots.** The optional services built on the core
(`tom_ai/core_extension`, the `tom_core_extensions` repository) are held to the
same documentation invariants as the core: the same README shape, the same
module documents, the same doc-link and dartdoc rules. They live in a sibling
repository, so a gate that walked only this one would stop reading them the day
they moved, and its count would not change to say so. Every gate therefore reads
both trees through the functions here, and one baseline file holds both.

**Paths are named relative to their own root.** A file in the extensions is
named `tom_core_agentic/lib/...`, exactly as it was when the package lived here,
so a report's first path segment is always the package. Package names are
unique across the two repositories, which is what makes that unambiguous.
"""
from __future__ import annotations

import os
import re
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parent

#: The `tom_core` repository (`tom_ai/core`).
REPO_ROOT = TOOL_DIR.parent

#: The `tom_core_extensions` repository (`tom_ai/core_extension`).
EXTENSIONS_ROOT = REPO_ROOT.parent / "core_extension"

#: Every root the gates read, the core first. A checkout without the
#: extensions reads the core alone.
ROOTS: tuple[Path, ...] = tuple(
    root for root in (REPO_ROOT, EXTENSIONS_ROOT) if root.is_dir()
)


def root_of(path: Path) -> Path:
    """The root [path] lies under; the core when it lies under neither."""
    resolved = Path(path).resolve()
    for root in ROOTS:
        if resolved == root or root in resolved.parents:
            return root
    return REPO_ROOT


def rel(path: Path) -> Path:
    """[path] relative to its own root (see the module comment)."""
    resolved = Path(path).resolve()
    for root in ROOTS:
        if resolved == root or root in resolved.parents:
            return resolved.relative_to(root)
    return Path(os.path.relpath(resolved, REPO_ROOT))


#: The folder of the core holding the samples and the two demo apps; a package
#: in it is found by its name like a top-level one.
SAMPLES = "tom_core_samples"


def package_dir(name: str) -> Path:
    """The directory of the package (or root-level folder) [name], in
    whichever root holds it -- at its top level, or, for a sample or demo app,
    in the core's `tom_core_samples/`; under the core when nothing does, so a
    gate that reports a missing package names the place it looked first.

    A folder holding a `pubspec.yaml` wins over one that merely exists: a
    package moved to the other root can leave its old folder behind with
    ignored files in it (a `pubspec.lock`, `.dart_tool/`), and resolving the
    name to that leftover would make every gate measure an empty package."""
    for root in ROOTS:
        if (root / name / "pubspec.yaml").is_file():
            return root / name
    for root in ROOTS:
        if (root / name).exists():
            return root / name
    if (REPO_ROOT / SAMPLES / name / "pubspec.yaml").is_file():
        return REPO_ROOT / SAMPLES / name
    return REPO_ROOT / name


def at(relative: str | Path) -> Path:
    """The absolute path of a root-relative [relative] path (the inverse of
    [rel]): its first segment names the package, which says which root."""
    parts = Path(relative).parts
    if not parts:
        return REPO_ROOT
    return package_dir(parts[0]).joinpath(*parts[1:])


def scope(subtree: str | None = None) -> list[Path]:
    """The roots a gate walks: every root, or the one directory [subtree]
    (a root-relative path, as a gate's command-line argument names it)."""
    return [at(subtree)] if subtree else list(ROOTS)


def glob_all(pattern: str) -> list[Path]:
    """`Path.glob(pattern)` over every root, the core's matches first."""
    found: list[Path] = []
    for root in ROOTS:
        found += sorted(root.glob(pattern))
    return found


def rglob_all(pattern: str) -> list[Path]:
    """`Path.rglob(pattern)` over every root, the core's matches first."""
    found: list[Path] = []
    for root in ROOTS:
        found += sorted(root.rglob(pattern))
    return found


def top_level_entries() -> list[Path]:
    """The entries directly under every root, each root's sorted by name."""
    found: list[Path] = []
    for root in ROOTS:
        found += sorted(root.iterdir())
    return found


def tracked_files(*pathspecs: str) -> list[Path]:
    """Every file `git ls-files` lists in every root, as absolute paths, the
    core's first. [pathspecs] narrow the listing as they would `git ls-files`
    in each repository; a root that is not a git checkout lists nothing."""
    import subprocess

    found: list[Path] = []
    for root in ROOTS:
        out = subprocess.run(
            ["git", "ls-files", "-z", "--", *pathspecs],
            cwd=root, capture_output=True, text=True,
        )
        if out.returncode != 0:
            continue
        found += [root / p for p in out.stdout.split("\0") if p]
    return found


#: A library that only forwards to another package's file: one `export` of a
#: `package:<name>/src/...` URI, and nothing else but comments.
_FORWARD = re.compile(r"^export\s+'package:(\w+)/(src/[^']+)';\s*$", re.M)


def forwarded_to(path: Path) -> Path | None:
    """The file [path] forwards to, when it is a forwarding library; else
    None.

    tom_core_kernel keeps a file at each path whose code moved to
    tom_core_kernel_base, so the library keeps its URI; the declarations are in
    the base. A gate that reads a module's declarations reads them through
    [module_source], which follows such a file to the one holding them."""
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    code = [line for line in text.splitlines()
            if line.strip() and not line.lstrip().startswith("//")]
    if len(code) != 1:
        return None
    match = _FORWARD.match(code[0])
    if match is None:
        return None
    target = package_dir(match.group(1)) / "lib" / match.group(2)
    return target if target.is_file() else None


def module_source(path: Path) -> Path:
    """The file holding the declarations of [path]: the file a forwarding
    library forwards to, else [path] itself."""
    return forwarded_to(path) or Path(path)


def read_source(path: Path) -> str:
    """The text of [module_source] of [path]."""
    return module_source(path).read_text(encoding="utf-8", errors="replace")


#: Packages whose modules' code partly lives in another package: the modules
#: tom_core_kernel documents keep their readme, guide, API summary and examples
#: in the kernel while part of their code (and its unit tests) moved to
#: tom_core_kernel_base, the kernel's slim base; the modules tom_flutter_ui
#: documents keep their readme, guide and API summary there while their code,
#: tests and examples moved to tom_flutter_ui_forms.
CODE_ELSEWHERE: dict[str, tuple[str, ...]] = {
    "tom_core_kernel": ("tom_core_kernel_base",),
    "tom_flutter_ui": ("tom_flutter_ui_forms",),
}

#: The package documenting each package of [CODE_ELSEWHERE]'s values.
DOCUMENTED_BY: dict[str, str] = {
    other: package
    for package, others in CODE_ELSEWHERE.items()
    for other in others
}


def code_counterparts(path: Path) -> list[Path]:
    """[path] and, for a path inside a package of [CODE_ELSEWHERE], the same
    path inside each package holding part of its code, where that exists.

    `tom_core_kernel/lib/src/tombase/json` answers itself and
    `tom_core_kernel_base/lib/src/tombase/json`: a gate asking what a kernel
    module declares or raises reads both."""
    found = [Path(path)]
    relative = rel(Path(path))
    if not relative.parts:
        return found
    for other in CODE_ELSEWHERE.get(relative.parts[0], ()):
        counterpart = package_dir(other).joinpath(*relative.parts[1:])
        if counterpart.exists():
            found.append(counterpart)
    return found
