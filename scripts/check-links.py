#!/usr/bin/env python3
"""Fails if a Markdown file links to a file or #heading in this repository that does not exist.

A link that climbs out of the repository is a page of the repository on GitHub, such as
../../releases/latest in the README. GitHub resolves it from /<owner>/<repo>/blob/<branch>/, so it
has to climb exactly two levels above the repository root and name one of the pages below. That way
the docs never spell out the owner, and a fork's links point at the fork.
"""
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
GITHUB_PAGES = {"actions", "discussions", "issues", "pulls", "releases", "security", "wiki"}


def anchors(text: str) -> set[str]:
    return {re.sub(r"[^\w\- ]", "", h.strip().lower()).replace(" ", "-")
            for h in re.findall(r"^#+\s+(.*)$", text, re.M)}


def main() -> int:
    files = [p for p in ROOT.rglob("*.md") if ".build" not in p.parts and "build" not in p.parts]
    broken = []
    for md in files:
        for target in re.findall(r"\]\(([^)\s]+)\)", md.read_text()):
            if target.startswith(("http://", "https://", "mailto:")):
                continue
            path, _, fragment = target.partition("#")
            if path:
                relative = pathlib.PurePath(os.path.relpath(os.path.normpath(md.parent / path), ROOT))
                if relative.parts[:1] == ("..",):
                    if relative.parts[:2] != ("..", "..") or len(relative.parts) < 3 \
                            or relative.parts[2] not in GITHUB_PAGES:
                        broken.append(f"{md.relative_to(ROOT)}: {target} (outside the repository, and not "
                                      f"one of its GitHub pages: ../../<{'|'.join(sorted(GITHUB_PAGES))}> from the root)")
                    continue
            file = (md.parent / path).resolve() if path else md.resolve()
            if not file.exists():
                broken.append(f"{md.relative_to(ROOT)}: {target} (no such file)")
            elif fragment and file.suffix == ".md" and fragment not in anchors(file.read_text()):
                broken.append(f"{md.relative_to(ROOT)}: {target} (no such heading)")
    print("\n".join(broken) or f"Links OK in {len(files)} Markdown files.")
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
