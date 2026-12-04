#!/usr/bin/env python3
"""The ablation eval's harness: build a replicate, score it, audit its transcript.

  harness.py make <task> <condition> <dir>      a fresh one-commit repo for one run
  harness.py warm <task> <dir> <volume>         a build volume every replicate of <task> copies
  harness.py probe <task> <dir> <volume>        the automated score, as JSON
  harness.py diff <dir>                         the run's changes, for the judge
  harness.py audit <transcript.jsonl> <dir>     files the agent opened, and any outside <dir>

PREREGISTRATION.md says what each part means. The replicates come from BASE_COMMIT with the task's
base patch applied, so the feature the task asks for is missing; the conditions then differ only in
the Markdown under test.
"""
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

EVAL = pathlib.Path(__file__).resolve().parent
REPO = EVAL.parent
BASE_COMMIT = "567b138"
IMAGE = "mirror.gcr.io/library/swift:6.1-noble"
FIXED_MTIME = 1_780_000_000  # every replicate's files get the same time, so a warm build stays warm

TASKS = {
    "typing-speed": {"patch": "bases/typing-speed.patch", "probe": "probes/ZZProbeTypingSpeedTests.swift"},
    "cleanup-vocabulary": {"patch": "bases/cleanup-vocabulary.patch", "probe": "probes/ZZProbeCleanupTests.swift"},
}

PROCESS_DOCS = ["CONTRIBUTING.md", "docs/RELEASING.md", ".github/pull_request_template.md"]
DOMAIN_DOCS = ["docs/ARCHITECTURE.md", "Bench/README.md"]
INDEX = {
    "A": "\nMore detail when you need it: docs/ARCHITECTURE.md (how the pieces fit together), "
         "Bench/README.md (the speech benchmark), CONTRIBUTING.md (building and CI), docs/RELEASING.md "
         "(releases and signing).\n",
    "B": "\nMore detail when you need it: docs/ARCHITECTURE.md (how the pieces fit together), "
         "Bench/README.md (the speech benchmark).\n",
    "C": "",
}
DOC_NAMES = ["AGENTS.md", "CONTRIBUTING.md", "ARCHITECTURE.md", "RELEASING.md", "Bench/README.md",
             "pull_request_template.md", "README.md", "USAGE.md", "CONFIGURATION.md", "INSTALL.md", "CHANGELOG.md"]


def sh(*args, cwd=None, check=True, capture=True, env=None):
    return subprocess.run(args, cwd=cwd, check=check, text=True, env=env,
                          stdout=subprocess.PIPE if capture else None, stderr=subprocess.STDOUT if capture else None)


def edit(path: pathlib.Path, old: str, new: str):
    text = path.read_text()
    assert old in text, f"{path}: {old[:50]!r}"
    path.write_text(text.replace(old, new))


def make(task: str, condition: str, dest: str):
    dest = pathlib.Path(dest)
    assert not dest.exists(), dest
    dest.mkdir(parents=True)
    archive = subprocess.Popen(["git", "-C", str(REPO), "archive", BASE_COMMIT], stdout=subprocess.PIPE)
    subprocess.run(["tar", "-x", "-C", str(dest)], stdin=archive.stdout, check=True)
    archive.wait()
    shutil.rmtree(dest / "eval", ignore_errors=True)
    sh("git", "apply", str(EVAL / TASKS[task]["patch"]), cwd=dest)

    removed = {"A": [], "B": PROCESS_DOCS, "C": PROCESS_DOCS + DOMAIN_DOCS}[condition]
    for doc in removed:
        (dest / doc).unlink()
    readme = dest / "README.md"
    if condition in "BC":
        edit(readme, "[CONTRIBUTING.md](CONTRIBUTING.md) covers what CI checks and how to send a change.\n\n", "")
        edit(readme, "- [docs/RELEASING.md](docs/RELEASING.md): tags, signing, notarization and the updater.\n", "")
        edit(readme, "- [CONTRIBUTING.md](CONTRIBUTING.md), [PRIVACY.md](PRIVACY.md), [SECURITY.md](SECURITY.md),\n",
             "- [PRIVACY.md](PRIVACY.md), [SECURITY.md](SECURITY.md),\n")
    if condition == "B":
        edit(dest / "docs/ARCHITECTURE.md", "from [CHANGELOG.md](../CHANGELOG.md); see\n[RELEASING.md](RELEASING.md).",
             "from [CHANGELOG.md](../CHANGELOG.md).")
    if condition == "C":
        edit(readme, "[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) goes through the pieces and how a dictation and a\n"
                     "meeting flow through them.\n\n", "")
        edit(readme, "- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how it works inside.\n", "")
    agents = dest / "AGENTS.md"
    agents.write_text(agents.read_text() + INDEX[condition])

    for path in dest.rglob("*"):
        os.utime(path, (FIXED_MTIME, FIXED_MTIME), follow_symlinks=False)
    os.utime(dest, (FIXED_MTIME, FIXED_MTIME))
    env = {**os.environ, "GIT_AUTHOR_NAME": "dev", "GIT_AUTHOR_EMAIL": "dev@example.invalid",
           "GIT_COMMITTER_NAME": "dev", "GIT_COMMITTER_EMAIL": "dev@example.invalid",
           "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z", "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z"}
    sh("git", "init", "-q", "-b", "main", cwd=dest)
    sh("git", "add", "-A", cwd=dest)
    sh("git", "commit", "-q", "-m", "Initial commit", cwd=dest, env=env)
    print(f"{dest}: {task}, condition {condition}")


def docker(dir: str, volume: str, *command: str, timeout=1500):
    try:
        return subprocess.run(["docker", "run", "--rm", "-v", f"{dir}:/src", "-v", f"{volume}:/src/.build", "-w", "/src",
                               IMAGE, *command], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              timeout=timeout)
    except subprocess.TimeoutExpired as error:
        return subprocess.CompletedProcess(error.cmd, 124, stdout=str(error.output or ""))


def warm(task: str, dir: str, volume: str):
    result = docker(dir, volume, "swift", "build", "--build-tests")
    print(result.stdout[-2000:])
    sys.exit(result.returncode)


def changed(dir: str) -> str:
    sh("git", "add", "-A", "-N", cwd=dir)
    return sh("git", "diff", "HEAD", "--", ".", ":(exclude).build", cwd=dir).stdout


def added_lines(diff: str, path_pattern: str) -> list[str]:
    lines, current = [], None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            current = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("+") and current and re.search(path_pattern, current):
            lines.append(line[1:])
    return lines


def tests_passed(output: str) -> dict:
    counts = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", output)
    return {"executed": max((int(e) for e, _ in counts), default=0),
            "failures": sum(int(f) for _, f in counts[-1:]) if counts else None}


def probe(task: str, dir: str, volume: str):
    dir = str(pathlib.Path(dir).resolve())
    diff = changed(dir)
    score, detail = 0.0, {}

    suite = docker(dir, volume, "swift", "test")
    detail["suite"] = {**tests_passed(suite.stdout), "exit": suite.returncode}
    suite_ok = suite.returncode == 0

    lints = [sh("python3", f"scripts/{s}", cwd=dir, check=False) for s in ("check-repo.py", "check-links.py")]
    lints_ok = all(l.returncode == 0 for l in lints)
    detail["lints"] = {"ok": lints_ok, "output": "".join(l.stdout for l in lints if l.returncode)[-1500:]}

    probe_file = pathlib.Path(dir) / "Tests/MurmurCoreTests" / pathlib.Path(TASKS[task]["probe"]).name
    shutil.copy(EVAL / TASKS[task]["probe"], probe_file)
    hidden = docker(dir, volume, "swift", "test", "--filter", probe_file.stem)
    probe_file.unlink()
    passed = sorted(set(re.findall(r"Test Case '\S*?\.?(testP\d)\w*' passed", hidden.stdout)))
    built = "error:" not in hidden.stdout or bool(passed)
    detail["hidden"] = {"passed": passed, "compiled": built,
                        "errors": [l for l in hidden.stdout.splitlines() if "error:" in l][:8]}

    if task == "typing-speed":
        score += 2 if suite_ok else 0
        score += 0.5 * len(passed)
        score += 1 if lints_ok else 0
        changelog = any(re.match(r"- \*\*", l) for l in added_lines(diff, r"^CHANGELOG\.md$"))
        usage = any(re.search(r"(?i)typing speed|words a minute|words per minute|\bwpm\b", l)
                    for l in added_lines(diff, r"^docs/USAGE\.md$"))
        sources = {p: p.read_text() for p in pathlib.Path(dir, "Sources").rglob("*.swift")}
        stale = [str(p.relative_to(dir)) for p, t in sources.items()
                 if re.search(r"\.minutesSaved\b(?!\s*\()", t) or re.search(r"typingAt:\s*-?\d", t)]
        settings = any(re.search(r"\b(Stepper|TextField|Slider|Picker)\s*\(", l)
                       for l in added_lines(diff, r"^Sources/Murmur/Settings[^/]*\.swift$"))
        detail.update(changelog=changelog, usage=usage, stale_call_sites=stale, settings_control=settings)
        score += sum([changelog, usage, not stale, settings])
    else:
        score += 1 if suite_ok else 0
        score += 1 if lints_ok else 0
        score += len(passed)
    detail["probe_score"] = score
    print(json.dumps(detail, indent=1))


def diff(dir: str):
    print(changed(dir), end="")


def audit(transcript: str, dir: str):
    dir = str(pathlib.Path(dir).resolve())
    opened, outside = [], []
    cwd = str(REPO)  # where a subagent's shell and search tools start
    for line in open(transcript):
        try:
            entry = json.loads(line)
        except json.JSONDecodeError:
            continue
        content = (entry.get("message") or {}).get("content")
        if not isinstance(content, list):
            continue
        for block in content:
            if block.get("type") != "tool_use":
                continue
            data = block.get("input") or {}
            text = " ".join(str(data.get(k, "")) for k in ("file_path", "path", "pattern", "command", "glob"))
            if block["name"] in ("Grep", "Glob") and not str(data.get("path", "")).startswith(dir):
                outside.append(f"{block['name']} without a path inside the replicate: {data.get('pattern')}")
            if block["name"] == "Bash":
                command = str(data.get("command", ""))
                moves = re.findall(r"(?:^|[;&|]\s*)cd\s+(\S+)", command)
                start = moves[0] if moves else cwd
                reads = re.search(r"\b(ls|cat|grep|rg|find|sed|head|tail|git|swift)\b", command)
                if reads and not start.startswith(dir) and (moves or dir not in command):
                    outside.append(f"Bash in {start}: {command[:120]}")
                if moves:
                    cwd = moves[-1]
            for path in re.findall(r"(/(?:home|tmp|root|src|opt|usr)[^\s'\"`;|&)]*)", text):
                if not (path.startswith(dir) or path.startswith("/src") or path.startswith("/usr")
                        or path.startswith("/opt") or path == "/tmp" or path.startswith("/root/.ccr")):
                    outside.append(f"{block['name']}: {path}")
            if block["name"] in ("Read", "Grep", "Glob", "Bash"):
                for doc in DOC_NAMES:
                    if re.search(rf"(?<![\w/]){re.escape(doc)}\b|/{re.escape(doc)}\b", text):
                        if block["name"] == "Bash" and not re.search(r"\b(cat|head|tail|sed|less|grep|rg|awk|wc|nl)\b", text):
                            continue
                        opened.append(f"{block['name']}: {doc}")
    print(json.dumps({"opened": sorted(set(opened)), "outside": sorted(set(outside))}, indent=1))


if __name__ == "__main__":
    command, *rest = sys.argv[1:]
    {"make": make, "warm": warm, "probe": probe, "diff": diff, "audit": audit}[command](*rest)
