#!/usr/bin/env python3
"""Checks the rules of this repository that a compiler doesn't, so they don't have to be written down.

Each check prints what is wrong and where. CI runs this in the "Docs and scripts" job.
`python3 scripts/check-repo.py` runs them all.
"""
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def tracked(*patterns: str) -> list[pathlib.Path]:
    out = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z", *patterns],
                         capture_output=True, text=True, check=True).stdout
    return [ROOT / p for p in out.split("\0") if p and (ROOT / p).is_file()]


def app_files_are_macos_only() -> list[str]:
    """The app target only builds on macOS; Linux CI compiles everything else, so every app file
    must be wrapped in #if os(macOS) ... #endif (LinuxStub.swift is the one exception)."""
    problems = []
    for path in tracked("Sources/Murmur/*.swift"):
        if path.name == "LinuxStub.swift":
            continue
        lines = [l.strip() for l in path.read_text().splitlines() if l.strip()]
        code = [l for l in lines if not l.startswith("//")]
        if not code or code[0] != "#if os(macOS)" or code[-1] != "#endif":
            problems.append(f"{path.relative_to(ROOT)}: start the file with `#if os(macOS)` and end it with `#endif`.")
    return problems


def looping_animations_stop_off_screen() -> list[str]:
    """A looping animation keeps the app awake. Every view that loops must stop when its window is
    off screen, which the views do by reading the `animationsRunning` environment value."""
    problems = []
    for path in tracked("Sources/*.swift"):
        text = re.sub(r"//.*", "", path.read_text())
        loops = re.search(r"\.repeatForever\(|TimelineView\(\s*\.(animation|periodic)", text)
        if loops and "animationsRunning" not in text:
            line = text[:loops.start()].count("\n") + 1
            problems.append(f"{path.relative_to(ROOT)}:{line}: a looping animation that never reads "
                            f"`animationsRunning`, so it keeps running with its window closed.")
    return problems


def changelog_bullets_have_bold_leads() -> list[str]:
    """The app shows each bullet's bold lead as What's New, and the release notes are the section
    for the tag, so every bullet under a version starts with `- **`, newest version first."""
    path = ROOT / "CHANGELOG.md"
    problems, versions, section = [], [], None
    for number, line in enumerate(path.read_text().splitlines(), 1):
        heading = re.match(r"^## (\S+)", line)
        if heading:
            section = heading.group(1)
            if not re.fullmatch(r"\d+\.\d+\.\d+", section):
                problems.append(f"CHANGELOG.md:{number}: `## {section}`: a section is a version like `## 1.2.3`.")
            else:
                versions.append((tuple(map(int, section.split("."))), number))
        elif section and line.startswith("- ") and not re.match(r"^- \*\*[^*]+\*\*", line):
            problems.append(f"CHANGELOG.md:{number}: start the bullet with a short bold lead, `- **Like this.**`.")
    for (newer, _), (older, number) in zip(versions, versions[1:]):
        if older >= newer:
            problems.append(f"CHANGELOG.md:{number}: versions go newest first.")
    return problems


def released_sections_gain_no_bullets() -> list[str]:
    """A version's release notes are published when its tag is pushed, so a bullet added to a
    released version's section never reaches anyone: new bullets go in a section for the next
    version. Uses the tags this clone has (CI fetches them all)."""
    tags = set(subprocess.run(["git", "-C", str(ROOT), "tag", "-l", "v*"],
                              capture_output=True, text=True).stdout.split())

    def bullets(text: str) -> dict[str, int]:
        counts, section = {}, None
        for line in text.splitlines():
            heading = re.match(r"^## (\d+\.\d+\.\d+)\s*$", line)
            if heading:
                section = heading.group(1)
                counts[section] = 0
            elif section and line.startswith("- "):
                counts[section] += 1
        return counts

    problems = []
    for version, count in bullets((ROOT / "CHANGELOG.md").read_text()).items():
        if f"v{version}" not in tags:
            continue
        released = subprocess.run(["git", "-C", str(ROOT), "show", f"v{version}:CHANGELOG.md"],
                                  capture_output=True, text=True)
        before = bullets(released.stdout).get(version) if released.returncode == 0 else None
        if before is not None and count > before:
            problems.append(f"CHANGELOG.md: {version} is already released (tag v{version}), so its new bullets "
                            f"would never be shown; put them in a section for the next version, above it.")
    return problems


def publisher_not_in_source() -> list[str]:
    """Builds derive who publishes them from the repository they are built from (AppIdentity,
    scripts/build-app.sh), so a fork works without edits: no file names this repository."""
    repository = os.environ.get("GITHUB_REPOSITORY", "")
    if not repository:
        url = subprocess.run(["git", "-C", str(ROOT), "remote", "get-url", "origin"],
                             capture_output=True, text=True).stdout.strip()
        found = re.search(r"github\.com[:/]([^/\s]+/[^/\s]+?)(?:\.git)?$", url)
        repository = found.group(1) if found else ""
    if not repository:
        return []
    owner = repository.split("/")[0]
    needles = [repository.lower(), f"com.github.{owner}".lower()]
    problems = []
    for path in tracked():
        try:
            text = path.read_text().lower()
        except UnicodeDecodeError:
            continue
        for needle in needles:
            if needle in text:
                problems.append(f"{path.relative_to(ROOT)}: names this repository ({needle}). Link relatively, "
                                f"or read it from AppIdentity.")
    return problems


def api_keys_are_listed() -> list[str]:
    """Every API key the code reads is in .env.example and in docs/CONFIGURATION.md."""
    keys = set()
    for path in tracked("Sources/*.swift"):
        keys.update(re.findall(r'"([A-Z][A-Z0-9_]*_API_KEY)"', path.read_text()))
    example = (ROOT / ".env.example").read_text()
    configuration = (ROOT / "docs/CONFIGURATION.md").read_text()
    problems = []
    for key in sorted(keys):
        if not re.search(rf"^{key}=", example, re.M):
            problems.append(f".env.example: add `{key}=`, which the code reads.")
        if f"`{key}`" not in configuration:
            problems.append(f"docs/CONFIGURATION.md: add `{key}` to the API keys table.")
    return problems


def screenshots_in_docs_exist() -> list[str]:
    """scripts/update-screenshots.sh copies named screenshots into docs/images; each name must be one
    Snapshots.swift makes, and each image must be there in both appearances."""
    script = (ROOT / "scripts/update-screenshots.sh").read_text()
    block = re.search(r"SHOTS=\((.*?)\)", script, re.S)
    names = block.group(1).split() if block else []
    snapshots = (ROOT / "Sources/Murmur/Snapshots.swift").read_text()
    problems = [] if names else ["scripts/update-screenshots.sh: no SHOTS list."]
    for name in names:
        if f'"{name}"' not in snapshots:
            problems.append(f"scripts/update-screenshots.sh: no screenshot named \"{name}\" in Snapshots.swift.")
        for image in (ROOT / "docs/images" / f"{name}.png", ROOT / "docs/images/dark" / f"{name}.png"):
            if not image.exists():
                problems.append(f"{image.relative_to(ROOT)}: missing; run scripts/update-screenshots.sh on a Mac.")
    return problems


CHECKS = [
    app_files_are_macos_only,
    looping_animations_stop_off_screen,
    changelog_bullets_have_bold_leads,
    released_sections_gain_no_bullets,
    publisher_not_in_source,
    api_keys_are_listed,
    screenshots_in_docs_exist,
]


def main() -> int:
    failed = False
    for check in CHECKS:
        problems = check()
        name = check.__name__.replace("_", " ")
        if problems:
            failed = True
            print(f"✗ {name}")
            for problem in problems:
                print(f"::error::{problem}" if os.environ.get("CI") else f"  {problem}")
        else:
            print(f"✓ {name}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
