#!/usr/bin/env python3
"""Check every reflection seed and segment against what the generator emits today.

Run from anywhere, by hand::

    python3 tool/sweep_reflection_seeds.py                 # every package (~40 s compiled)
    python3 tool/sweep_reflection_seeds.py todo_domain ops # a subset, by name or name part
    python3 tool/sweep_reflection_seeds.py --regenerate    # regenerate each package, then check it (~3 min)
    python3 tool/sweep_reflection_seeds.py --jit           # through `dart run`, not compiled (~5 min)
    python3 tool/sweep_reflection_seeds.py --status        # the last sweep, and what moved since
    python3 tool/sweep_reflection_seeds.py --list          # the packages it would check, in order
    python3 tool/sweep_reflection_seeds.py --needed        # what can the change since HEAD move?
    python3 tool/sweep_reflection_seeds.py --needed=<ref>  # ... the change since <ref>
    python3 tool/sweep_reflection_seeds.py --help          # this text

Exits 0 only when every selected package was measured and is up to date.

**What it checks.** Every package of the repository with a generated seed
(``*.reflection.dart``) or a reflection segment
(``lib/src/<package>.reflection_segment.dart``, written for a package with
``reflection_segment: true``): the framework packages, whose own tests and
examples carry seeds and which carry the segments of their classes, and the
samples. They are found by those files, tracked or not yet, and run in
dependency order -- a package before those that take it by path -- so a
segment is current before the seeds that link against it are checked.

**Why this exists.** A seed holds the classes no segment holds and is linked
against the segments of the packages it reaches; a segment holds its package's
classes and records a fingerprint (its sources, the foreign declarations it
depends on, the generator). Either goes stale **without any edit in the package
that holds it** -- a new ``tom_reflection_generator``, a declaration a segment
depends on -- and a segment goes stale with **any** edit to its package's
``lib/``. A stale one still analyzes and still passes every suite, and
``check_reflection_artifacts.py`` checks only that the names it cites resolve.
The one detector is the generator's own ``./reflection_generation.sh --check``,
per package, which also names a stale segment of a package a seed reaches.

**Why it is not a gate.** Each package's check is a full generation run: about
40 s for all 23 packages compiled, about 5 minutes through `dart run`, and about
3 minutes to regenerate them all (2026-12-09, mbp), plus about 20 s per binary to
compile the generator after it changes -- against a gate suite of three.
It is a script you run, and the moments to run it are named in
`tom_core_samples/README.md` § "Reflection seeds": after a framework change a
sample reaches, after a generator upgrade, and before a release. Nothing runs it
on a schedule -- the workspace starts builds and checks by hand.

**Remembering to run it** is what failed twice, so the script records each
full sweep (a subset is not recorded, since it does not say every seed is
fresh) (machine-local, in ``tool/ztmp/reflection_sweep/last_run.json``) and
``--status`` answers the question that matters without the five minutes:
when the last sweep ran, what it found, and which inputs have changed since --
every framework package's ``lib/`` and each swept package, compared by content
without the generated files, so an uncommitted edit counts and the commit that
records regenerated seeds and segments does not.

**The generator runs compiled.** Through `dart run` the generator runs JIT, and
warming up the analyzer is most of a run: the 23 checks take about 290 s that
way and about 40 s compiled ahead of time (2026-12-09, mbp;
reflection_optimization.md § 2.1 and § 4.5 in the reflection quest). So the sweep
compiles the generator each seed resolves with `dart compile exe`, against
that seed's own package config, into
``.dart_tool/reflection_generator/<generator version>+<Dart SDK>+<closure>/``
of this repository (gitignored). ``<closure>`` hashes every package of the
generator's resolved dependency closure (``.dart_tool/package_graph.json``):
hosted ones by name, version and location, path ones -- the generator itself,
for the samples that take it by path -- by the content of their
``pubspec.yaml``, ``lib/`` and ``bin/``. Seeds resolving the same closure share
one binary; an edit, an upgrade or another SDK builds a new one, once (about
20 s). A full sweep removes the binaries no sweep has used for a day (a sweep
running beside it may still need one it did not use). Nothing is installed
elsewhere and nothing is scheduled.

The sweep still runs each package's ``reflection_generation.sh`` -- one code
path, with the package's own arguments -- and hands it the binary in
``TOM_REFLECTION_GENERATOR``, which the script runs instead of `dart run`. The
same works by hand: ``TOM_REFLECTION_GENERATOR=<binary> ./reflection_generation.sh``.
A seed whose generator cannot be compiled (no package graph, a failed compile)
runs through `dart run`, and the sweep says so. ``--jit`` runs every seed
through `dart run`; the verdicts and the seeds are the same either way.

``--regenerate`` runs each script without ``--check`` first (rewriting the
seed), then checks it as usual.

**Verdicts, one per seed:**

``FRESH``
    The generator checked the package's seeds and segment and found them equal
    to what it emits.
``STALE``
    The generator named a file as differing (or missing): a seed, the package's
    segment or its manifest, or the segment of a package a seed reaches. The
    remedy is to run ``./reflection_generation.sh`` in that package (a stale
    segment of another package is regenerated by its own package's run, or by
    the seed's run that reaches it), run its suite against the result, and
    commit what moved with the change that moved it.
``FAILED``
    The generator could not check -- a resolution failure, a pub cache that
    cannot supply a locked package. Its log is named.
``NOT MEASURED``
    The run exited cleanly without checking anything. Reported as its own
    verdict rather than as fresh: a script that matched no file is not a seed
    that passed.

A package holding a seed or a segment without a ``reflection_generation.sh``
beside its pubspec is reported -- it has output nobody can check.

**What is needed?** ``--needed`` answers it from the diff, without the sweep:
the ``lib/`` of every framework package and every package with a segment,
against ``HEAD``, or against ``<ref>`` with ``--needed=<ref>`` (for a todo whose
changes are committed already), uncommitted and untracked files included,
generated files left out. It names each package the change owes a run, and
why:

* a package with a segment whose ``lib/`` sources changed at all -- the
  manifest hashes them, so a comment is enough; regenerating a segment takes
  seconds;
* a package with a segment whose manifest lists a declaration of a changed
  library of another package (a mixin its classes apply, a constant they name);
* a package whose seed emits a class of a changed library (the seed imports
  that library for its own mirrors), when the change can move a mirror: the
  file carries a reflection annotation (``@tomReflector``), or the change
  touches a public declaration -- a type, a public member or getter, a
  constructor parameter (``this.x`` / ``super.x``), a parameter of a public
  signature.

A seed holds only the classes no segment holds and refers to the others by
their ``Type``, so a framework change moves the framework package's segment
and, as a rule, no seed: adding a public member to a reflected kernel class and
regenerating the kernel's segment leaves all 23 packages fresh (2026-12-09).
The check is lexical and leans towards ``NEEDED``. It ends with the
``--regenerate`` command for exactly those packages. A change to a
``build.yaml``, a pubspec or the generator is not read; run the full sweep after
one. Exit 0 for not needed, 1 for needed (each reason listed), 2 for an error.

The full output of each check is kept under
``tool/ztmp/reflection_sweep/<package>.log``.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote, urlparse

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT = "reflection_generation.sh"
LOG_DIR = REPO_ROOT / "tool" / "ztmp" / "reflection_sweep"
RECORD = LOG_DIR / "last_run.json"

GENERATOR = "tom_reflection_generator"
#: Where the compiled generators live, one folder per resolved closure.
COMPILED = REPO_ROOT / ".dart_tool" / "reflection_generator"
#: What reflection_generation.sh runs instead of `dart run` when it is set.
GENERATOR_ENV = "TOM_REFLECTION_GENERATOR"
#: How long a compiled generator no sweep uses is kept.
UNUSED_FOR = 24 * 3600

#: What the generator writes: a seed, a package's segment and its manifest.
SEED_SUFFIX = ".reflection.dart"
SEGMENT_SUFFIX = ".reflection_segment.dart"
OUTPUT_SUFFIXES = (SEED_SUFFIX, SEGMENT_SUFFIX,
                   ".reflection_segment.manifest.yaml")

STALE_LINE = re.compile(r"^\s*STALE(?: \([a-z]+\))?: (.+?)\s*$", re.M)
SUCCEEDED = re.compile(r"Reflection check succeeded .*?(\d+) up to date")
FAILED = re.compile(r"Reflection (?:check|generation) FAILED")


@dataclass
class Result:
    package: str
    verdict: str
    seconds: float
    stale: list[str] = field(default_factory=list)
    log: str = ""
    #: `compiled` or `dart run`: how the generator ran.
    runner: str = ""


def dart_sdk_version() -> str:
    out = subprocess.run(["dart", "--version"], capture_output=True, text=True)
    match = re.search(r"Dart SDK version: (\S+)", out.stdout + out.stderr)
    return match.group(1) if match else "unknown"


def _content(root: Path) -> bytes:
    """The sources a compiled generator is built from, of a path package."""
    hasher = hashlib.sha256()
    files = [root / "pubspec.yaml"] + sorted(
        f for sub in ("lib", "bin") for f in (root / sub).rglob("*.dart"))
    for f in files:
        if f.is_file():
            hasher.update(str(f.relative_to(root)).encode() + b"\0")
            hasher.update(f.read_bytes() + b"\0")
    return hasher.digest()


def generator_build(package: str, sdk: str) -> tuple[str, Path, Path] | str:
    """(key, entry point, package config) of the generator [package]
    resolves, or why it cannot be compiled."""
    tool = REPO_ROOT / package / ".dart_tool"
    config_file = tool / "package_config.json"
    graph_file = tool / "package_graph.json"
    if not config_file.is_file() or not graph_file.is_file():
        return ("no .dart_tool/package_config.json or package_graph.json "
                "(run pub get)")
    config = json.loads(config_file.read_text(encoding="utf-8"))
    def root_of(uri: str) -> Path:
        if uri.startswith("file://"):
            return Path(unquote(urlparse(uri).path))
        return Path(os.path.normpath(config_file.parent / unquote(uri)))

    roots = {entry["name"]: root_of(entry["rootUri"])
             for entry in config["packages"]}
    graph = {p["name"]: p for p in json.loads(
        graph_file.read_text(encoding="utf-8"))["packages"]}
    if GENERATOR not in graph or GENERATOR not in roots:
        return f"{GENERATOR} is not among its dependencies"
    closure, queue = set(), [GENERATOR]
    while queue:
        name = queue.pop()
        if name in closure or name not in graph:
            continue
        closure.add(name)
        queue.extend(graph[name].get("dependencies", []))
    hasher = hashlib.sha256(sdk.encode())
    for name in sorted(closure):
        root = roots.get(name)
        hasher.update(f"{name}@{graph[name].get('version')}\0".encode())
        if root is None:
            continue
        if f"{os.sep}hosted{os.sep}" in str(root):
            hasher.update(str(root).encode() + b"\0")
        else:
            hasher.update(_content(root))
    version = graph[GENERATOR].get("version", "unknown")
    key = f"{version}+{sdk}+{hasher.hexdigest()[:12]}"
    entry = roots[GENERATOR] / "bin" / f"{GENERATOR}.dart"
    return key, entry, config_file


def compiled_generator(package: str, sdk: str,
                       built: dict[str, Path | str]) -> Path | str:
    """The compiled generator for [package], built when missing; or why
    there is none. [built] remembers the answer per key for this sweep."""
    build = generator_build(package, sdk)
    if isinstance(build, str):
        return build
    key, entry, config_file = build
    if key in built:
        return built[key]
    binary = COMPILED / key / GENERATOR
    if not binary.is_file():
        print(f"    compiling {GENERATOR} {key} ...", flush=True)
        binary.parent.mkdir(parents=True, exist_ok=True)
        # A name of this process's own, renamed into place: a sweep running
        # beside it never sees half a binary.
        partial = binary.with_name(f"{GENERATOR}.{os.getpid()}.partial")
        run = subprocess.run(
            ["dart", "compile", "exe", f"--packages={config_file}",
             str(entry), "-o", str(partial)],
            capture_output=True, text=True)
        if run.returncode != 0 or not partial.is_file():
            partial.unlink(missing_ok=True)
            built[key] = (f"dart compile exe failed: "
                          f"{(run.stdout + run.stderr).strip()[-300:]}")
            return built[key]
        partial.rename(binary)
    # Marks it used, for remove_unused_binaries.
    os.utime(binary)
    built[key] = binary
    return binary


def remove_unused_binaries(used: set[str]) -> None:
    """Removes the compiled generators this full sweep did not use and no
    sweep has used for [UNUSED_FOR] seconds."""
    if not COMPILED.is_dir():
        return
    cutoff = time.time() - UNUSED_FOR
    for folder in COMPILED.iterdir():
        binary = folder / GENERATOR
        last_used = binary.stat().st_mtime if binary.is_file() else 0
        if folder.is_dir() and folder.name not in used and last_used < cutoff:
            shutil.rmtree(folder, ignore_errors=True)


def git(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=REPO_ROOT, capture_output=True,
                          text=True, check=True).stdout


def _path_dependencies(package: str) -> set[str]:
    """The packages of this repository [package] takes by path, as paths
    relative to the repository."""
    pubspec = REPO_ROOT / package / "pubspec.yaml"
    found = set()
    section = None
    for line in pubspec.read_text(encoding="utf-8").splitlines():
        if re.match(r"^(dependencies|dev_dependencies):", line):
            section = line
        elif re.match(r"^\S", line):
            section = None
        match = re.match(r"^\s+path:\s*['\"]?([^'\"\s]+)", line)
        if section and match:
            target = (REPO_ROOT / package / match.group(1)).resolve()
            if target.is_relative_to(REPO_ROOT):
                found.add(target.relative_to(REPO_ROOT).as_posix())
    return found


def in_dependency_order(packages: list[str]) -> list[str]:
    """[packages] with each after those of them it takes by path; otherwise
    by path. A segment is generated before the seeds that link against it."""
    remaining = sorted(packages)
    dependencies = {p: _path_dependencies(p) & set(packages) for p in packages}
    ordered: list[str] = []
    while remaining:
        ready = [p for p in remaining if dependencies[p] <= set(ordered)]
        # A cycle cannot be ordered; take the rest by path.
        for package in ready or remaining:
            ordered.append(package)
            remaining.remove(package)
            if not ready:
                break
    return ordered


def framework_packages() -> list[str]:
    """The repository's own packages: a top-level folder with a pubspec and a
    `lib/`, in dependency order. Their `lib/` is what a seed or another
    package's segment can refer to."""
    return in_dependency_order([
        d.name for d in REPO_ROOT.iterdir()
        if (d / "pubspec.yaml").is_file() and (d / "lib").is_dir()])


def _package_of(path: str) -> str | None:
    """The package (folder with a pubspec, relative to the repository) a
    repository path belongs to."""
    folder = (REPO_ROOT / path).parent
    while folder != REPO_ROOT and folder.is_relative_to(REPO_ROOT):
        if (folder / "pubspec.yaml").is_file():
            return folder.relative_to(REPO_ROOT).as_posix()
        folder = folder.parent
    return None


def output_files() -> list[str]:
    """Every seed and segment library of the repository, tracked or not yet
    (a segment generated for the first time is checked before its commit)."""
    patterns = [f"*{SEED_SUFFIX}", f"*{SEGMENT_SUFFIX}"]
    names = git("ls-files", "--", *patterns).split() + git(
        "ls-files", "--others", "--exclude-standard", "--", *patterns).split()
    return sorted(set(names))


def seed_packages() -> tuple[list[str], list[str]]:
    """Packages with a seed or a segment, in dependency order, and those
    among them with no script."""
    packages = {p for p in map(_package_of, output_files()) if p}
    ordered = in_dependency_order(sorted(packages))
    unscripted = [p for p in ordered
                  if not (REPO_ROOT / p / SCRIPT).is_file()]
    return [p for p in ordered if p not in unscripted], unscripted


def segment_packages() -> list[str]:
    """Packages with a segment, in dependency order."""
    return in_dependency_order(sorted({
        p for f in output_files() if f.endswith(SEGMENT_SUFFIX)
        for p in [_package_of(f)] if p}))


def classify(package: str, exit_code: int, output: str) -> Result:
    # The generator names a stale file twice, once absolute and once relative
    # to the package; report each once, relative to the repository.
    root = REPO_ROOT / package
    stale = sorted({
        str((root / found).resolve().relative_to(REPO_ROOT))
        for found in STALE_LINE.findall(output)
    })
    if stale:
        return Result(package, "STALE", 0, stale)
    if exit_code != 0 or FAILED.search(output):
        return Result(package, "FAILED", 0)
    match = SUCCEEDED.search(output)
    if match and int(match.group(1)) > 0:
        return Result(package, "FRESH", 0)
    return Result(package, "NOT MEASURED", 0)


def check(package: str, binary: Path | None = None,
          regenerate: bool = False) -> Result:
    """Runs [package]'s script with `--check` -- after a run without it when
    [regenerate] -- with the compiled [binary], or through `dart run`."""
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    log = LOG_DIR / f"{package.replace('/', '__')}.log"
    env = dict(os.environ)
    env.pop(GENERATOR_ENV, None)
    if binary is not None:
        env[GENERATOR_ENV] = str(binary)
    started = time.monotonic()
    output = ""
    if regenerate:
        run = subprocess.run([f"./{SCRIPT}"], cwd=REPO_ROOT / package,
                             capture_output=True, text=True, env=env)
        output = run.stdout + run.stderr + "\n--- check ---\n"
    run = subprocess.run([f"./{SCRIPT}", "--check"], cwd=REPO_ROOT / package,
                         capture_output=True, text=True, env=env)
    output += run.stdout + run.stderr
    log.write_text(output, encoding="utf-8")
    result = classify(package, run.returncode, output)
    result.seconds = round(time.monotonic() - started, 1)
    result.log = str(log.relative_to(REPO_ROOT))
    result.runner = "compiled" if binary is not None else "dart run"
    return result


def digest(paths: list[Path]) -> str:
    """One hash over the content of [paths], as they are on disk now."""
    hasher = hashlib.sha256()
    for path in sorted(paths):
        hasher.update(str(path.relative_to(REPO_ROOT)).encode())
        hasher.update(b"\0")
        hasher.update(path.read_bytes() if path.is_file() else b"<absent>")
        hasher.update(b"\0")
    return hasher.hexdigest()


def tracked(pathspec: str) -> list[Path]:
    return [REPO_ROOT / name for name in git("ls-files", "--", pathspec).split()]


def input_digests(packages: list[str]) -> dict[str, str]:
    """A content digest of everything that can move a seed or a segment, by
    input.

    Every framework package is read through `lib/` (`<package>/lib`): its
    classes are what a segment holds or a seed refers to, and its tests and
    docs cannot reach a mirror. A swept package is read whole except for what
    the generator writes, plus its `pubspec.lock`, which pins the generator and
    is not tracked.
    """
    digests = {f"{name}/lib": digest(
        [f for f in tracked(f"{name}/lib")
         if not f.name.endswith(OUTPUT_SUFFIXES)])
        for name in framework_packages()}
    for package in packages:
        files = [f for f in tracked(package)
                 if not f.name.endswith(OUTPUT_SUFFIXES)]
        files.append(REPO_ROOT / package / "pubspec.lock")
        digests[package] = digest(files)
    return digests


def status() -> int:
    if not RECORD.is_file():
        print("No sweep has been recorded on this machine. Run:\n"
              "    python3 tool/sweep_reflection_seeds.py")
        return 1
    record = json.loads(RECORD.read_text(encoding="utf-8"))
    print(f"last sweep : {record['finished']} at commit {record['commit'][:10]}")
    for row in record["results"]:
        print(f"  {row['verdict']:13} {row['package']}")
    now = input_digests([r["package"] for r in record["results"]])
    then = record.get("inputs")
    if then is None:
        print("The recorded sweep holds no input digests, so what changed since "
              "cannot be told. Run the sweep again.")
        return 1
    changed = sorted(k for k in now if then.get(k) != now[k])
    if changed:
        print("changed since, so the seeds and segments are unverified:")
        for name in changed:
            print(f"  {name}")
    else:
        print("changed since: nothing that can move a seed or a segment")
    healthy = all(r["verdict"] == "FRESH" for r in record["results"])
    if changed or not healthy:
        print("Run the sweep again before relying on the seeds.")
        return 1
    return 0


#: A reflection annotation on a declaration.
ANNOTATION = re.compile(r"^\s*@(?:tomReflector|TomReflector|reflector)\b",
                        re.M)
#: Declarations whose change moves what a seed can mirror.
_TYPE_DECL = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:abstract|sealed|base|final|interface)\s+)*"
    r"(?:class|mixin|enum|extension(?:\s+type)?|typedef)\s+[A-Za-z]")
_CTOR_PARAM = re.compile(r"\b(?:this|super)\.[A-Za-z]\w*")
_MEMBER = re.compile(
    r"^(?:(?:static|final|const|late|var|external|factory|abstract|covariant)\s+)*"
    r"(?:[\w<>?,.\[\] ]+?\s+)?(?:(?:get|set|operator)\s+)?"
    r"([A-Za-z]\w*)(?:\.\w+)?\s*(?:\(|;|=|=>|\{|<)")
_PARAM = re.compile(
    r"^(?:required\s+)?(?:covariant\s+)?[\w<>?,.\[\] ]+?\s+([A-Za-z]\w*)"
    r"(?:\s*=\s*[^,:]+)?\s*[,)\]}]?\s*$")
_STATEMENT = ("return ", "if ", "if(", "for ", "for(", "while ", "switch ",
              "throw ", "await ", "assert", "case ", "else", "try", "catch",
              "final ", "var ", "yield", "break", "continue", "super(",
              "this(", "print(")


def _public_declaration(line: str) -> str | None:
    """Why [line] (one added or removed line) changes a public declaration,
    or None."""
    stripped = line.strip()
    if not stripped or stripped.startswith(("//", "*", "/*", "import ",
                                            "export ", "part ", "library")):
        return None
    indent = len(line) - len(line.lstrip(" "))
    if _CTOR_PARAM.search(stripped) and ":" not in stripped.split("//")[0]:
        return "a constructor parameter"
    if _TYPE_DECL.match(stripped):
        return "a type declaration"
    if indent <= 2 and not stripped.endswith(",") and \
            not stripped.startswith(_STATEMENT[:12]) and not \
            stripped.startswith(("}", ")", "]", "@")):
        m = _MEMBER.match(stripped)
        if m and not m.group(1).startswith("_"):
            return f"the public declaration `{m.group(1)}`"
    if 2 <= indent <= 6 and ":" not in stripped and not stripped.startswith(
            _STATEMENT) and not stripped.endswith(";"):
        m = _PARAM.match(stripped)
        if m and not m.group(1).startswith("_") and " " in stripped:
            return f"the parameter `{m.group(1)}` of a signature"
    return None


#: Generated sources: a change to one is the generator's, not an input.
GENERATED = re.compile(
    r"\.(reflection|reflection_segment|g|versioner|b)\.dart$")
#: An import of a seed: the library URI and the prefix it is imported as.
SEED_IMPORT = re.compile(r"^import\s+'([^']+)'\s+as\s+(prefix\d+);", re.M)
#: A class mirror a seed emits, by the prefix of its library.
SEED_CLASS = re.compile(r"ClassMirrorImpl<(prefix\d+)\.\w+")


def package_uri(path: str) -> str | None:
    """The `package:` URI of a repository file under a package's `lib/`."""
    package = _package_of(path)
    if package is None:
        return None
    relative = Path(path).relative_to(package)
    if relative.parts[0] != "lib":
        return None
    pubspec = (REPO_ROOT / package / "pubspec.yaml").read_text(encoding="utf-8")
    name = re.search(r"^name:\s*(\S+)", pubspec, re.M).group(1)
    return f"package:{name}/{Path(*relative.parts[1:]).as_posix()}"


def _changed_sources(base: str, libs: list[str]) -> dict[str, list[str]]:
    """The hand-written `.dart` files under [libs] that differ from [base],
    with their added and removed lines (an untracked file: all its lines)."""
    diff = git("diff", "--unified=0", base, "--", *libs)
    untracked = git("ls-files", "--others", "--exclude-standard", "--",
                    *libs).split()
    changed: dict[str, list[str]] = {}
    current = None
    for line in diff.splitlines():
        if line.startswith("+++ ") or line.startswith("--- "):
            name = line[4:]
            if name != "/dev/null":
                current = name[2:]
                changed.setdefault(current, [])
            continue
        if current and line[:1] in "+-" and not line.startswith(("+++", "---")):
            changed[current].append(line[1:])
    for name in untracked:
        if name.endswith(".dart"):
            changed[name] = (REPO_ROOT / name).read_text().splitlines()
    return {name: lines for name, lines in changed.items()
            if name.endswith(".dart") and not GENERATED.search(name)}


def _public_change(name: str, lines: list[str]) -> str | None:
    """Why the change to [name] can move a mirror of its classes, or None."""
    path = REPO_ROOT / name
    source = path.read_text() if path.exists() else "\n".join(lines)
    if ANNOTATION.search(source):
        return "carries a reflection annotation"
    for line in lines:
        why = _public_declaration(line)
        if why:
            return f"changes {why} ({line.strip()[:60]})"
    return None


def _foreign_libraries(package: str) -> set[str]:
    """The libraries of other packages whose declarations [package]'s segment
    depends on (its manifest's `foreignDeclarations`)."""
    manifests = list((REPO_ROOT / package / "lib" / "src").glob(
        "*.reflection_segment.manifest.yaml"))
    libraries = set()
    for manifest in manifests:
        text = manifest.read_text(encoding="utf-8")
        block = re.search(r"^foreignDeclarations:\n((?:[ ].*\n)*)", text, re.M)
        for key in re.findall(r"^\s+'?[a-z]+ ([^#']+)#", block.group(1) if
                              block else "", re.M):
            libraries.add(key)
    return libraries


def _emitted_libraries(seed: str) -> set[str]:
    """The libraries whose classes [seed] emits as its own mirrors."""
    text = (REPO_ROOT / seed).read_text(encoding="utf-8")
    prefixes = {prefix: uri for uri, prefix in SEED_IMPORT.findall(text)}
    return {prefixes[p] for p in SEED_CLASS.findall(text) if p in prefixes}


def needed(base: str) -> int:
    """Answers which segments and seeds the change since [base] can move.

    A segment's manifest hashes its package's sources, so any change to them
    makes the segment stale (regenerating it takes seconds); a segment also
    depends on the foreign declarations its manifest lists. A seed holds only
    the classes no segment holds, so a framework change moves it only when it
    changes a class the seed emits itself.
    """
    sources = sorted(set(framework_packages()) | set(segment_packages()))
    try:
        changed = _changed_sources(base, [f"{p}/lib" for p in sources])
    except subprocess.CalledProcessError as e:
        print(f"git diff against {base} failed: {e.stderr.strip()}",
              file=sys.stderr)
        return 2
    uris = {name: package_uri(name) for name in changed}
    public = {name: _public_change(name, lines)
              for name, lines in changed.items()}
    reasons: dict[str, list[str]] = {}
    for package in segment_packages():
        own = [n for n in changed if _package_of(n) == package]
        if own:
            reasons.setdefault(package, []).append(
                f"segment: {len(own)} source file(s) changed "
                f"({', '.join(sorted(Path(n).name for n in own)[:3])}"
                f"{', ...' if len(own) > 3 else ''})")
        foreign = _foreign_libraries(package)
        for name in changed:
            if uris[name] in foreign and _package_of(name) != package:
                reasons.setdefault(package, []).append(
                    f"segment: depends on a declaration of {uris[name]}")
    for seed in output_files():
        if not seed.endswith(SEED_SUFFIX):
            continue
        package = _package_of(seed)
        emitted = _emitted_libraries(seed)
        for name in changed:
            if (uris[name] in emitted and public[name]
                    and _package_of(name) != package):
                reasons.setdefault(package, []).append(
                    f"seed {Path(seed).name}: emits classes of "
                    f"{uris[name]}, which {public[name]}")
    if not reasons:
        print(f"NOT NEEDED: no segment's sources and no class a seed emits "
              f"changed since {base}.")
        return 0
    print(f"NEEDED: {len(reasons)} package(s) since {base}:")
    for package in in_dependency_order(sorted(reasons)):
        print(f"  {package}")
        for reason in dict.fromkeys(reasons[package]):
            print(f"    {reason}")
    names = " ".join(Path(p).name for p in in_dependency_order(sorted(reasons)))
    print(f"Regenerate and check them with:\n"
          f"  python3 tool/sweep_reflection_seeds.py --regenerate {names}")
    return 1


OPTIONS = ("--status", "--list", "--needed", "--help", "-h", "--jit",
           "--regenerate")


def main(argv: list[str]) -> int:
    unknown = [a for a in argv if a.startswith("-") and a not in OPTIONS
               and not a.startswith("--needed=")]
    if unknown:
        # An unknown option is refused rather than ignored: ignored, it would
        # start the full fifteen-minute sweep the caller did not ask for.
        print(f"unknown option {' '.join(unknown)}; see --help", file=sys.stderr)
        return 2
    if "--help" in argv or "-h" in argv:
        print(__doc__)
        return 0
    if argv == ["--status"]:
        return status()
    if len(argv) == 1 and argv[0].startswith("--needed"):
        return needed(argv[0].partition("=")[2] or "HEAD")
    packages, unscripted = seed_packages()
    wanted = [a for a in argv if not a.startswith("-")]
    jit = "--jit" in argv
    regenerate = "--regenerate" in argv
    if wanted:
        # An exact name selects that package alone, so `todo_domain` does not
        # also pick `advanced_todo_domain`; anything else is a name part.
        names = {Path(p).name for p in packages}
        packages = [p for p in packages
                    if any(w in (p, Path(p).name)
                           or (w not in names and w in p) for w in wanted)]
        if not packages:
            print(f"no seeded package matches {' '.join(wanted)}",
                  file=sys.stderr)
            return 2
    if "--list" in argv:
        for p in packages:
            print(p)
        for p in unscripted:
            print(f"{p}  (no {SCRIPT})")
        return 0

    if shutil.which("dart") is None:
        # Without it every check fails at once and the sweep reports each seed
        # FAILED in 0 s, which reads as a broken generator rather than a PATH.
        print("dart is not on PATH; put the Flutter SDK's bin directory on it "
              "first", file=sys.stderr)
        return 2

    commit = git("rev-parse", "HEAD").strip()
    # Taken before the checks, so an edit made while they run reads as a
    # change at the next --status rather than being certified by this sweep.
    inputs = input_digests(packages)
    sdk = dart_sdk_version()
    built: dict[str, Path | str] = {}
    used: set[str] = set()
    sweep_started = time.monotonic()
    results: list[Result] = []
    for index, package in enumerate(packages, 1):
        print(f"[{index}/{len(packages)}] {package} ...", flush=True)
        binary = None
        if not jit:
            compiled = compiled_generator(package, sdk, built)
            if isinstance(compiled, Path):
                binary = compiled
                used.add(compiled.parent.name)
            else:
                print(f"    no compiled generator ({compiled}); "
                      f"through `dart run`", flush=True)
        result = check(package, binary, regenerate)
        results.append(result)
        print(f"    {result.verdict} in {result.seconds:.0f} s "
              f"({result.runner})", flush=True)
    sweep_seconds = round(time.monotonic() - sweep_started, 1)

    print()
    for r in results:
        print(f"{r.verdict:13} {r.package:32} {r.seconds:6.0f} s  {r.runner}")
        for path in r.stale:
            print(f"{'':13} stale: {path}")
        if r.verdict in ("FAILED", "NOT MEASURED"):
            print(f"{'':13} log:   {r.log}")
    for p in unscripted:
        print(f"{'UNCHECKABLE':13} {p:32}  has generated output and no {SCRIPT}")

    if not wanted:
        RECORD.write_text(json.dumps({
            "finished": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "commit": commit,
            "seconds": sweep_seconds,
            "inputs": inputs,
            "results": [asdict(r) for r in results],
        }, indent=1) + "\n", encoding="utf-8")
        if not jit and used:
            remove_unused_binaries(used)

    bad = [r for r in results if r.verdict != "FRESH"]
    print()
    with_segment = set(segment_packages())
    print(f"packages checked         : {len(results)} "
          f"({sum(r.package in with_segment for r in results)} with a segment)")
    print(f"sweep time               : {sweep_seconds:.0f} s")
    print(f"not fresh                : {len(bad)}")
    print(f"without a script         : {len(unscripted)}")
    if any(r.verdict == "STALE" for r in results):
        print("Regenerate each stale package with ./reflection_generation.sh, "
              "run its suite, and commit what moved with the change that moved "
              "it.")
    return 0 if not bad and not unscripted else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
