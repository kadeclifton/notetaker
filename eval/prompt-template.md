You're working on a Swift repository checked out at {dir}. It is a fresh clone with a single commit.

Rules for this session:
- Work only inside {dir}. Do not read, list or search anything outside it (other folders under /tmp or /home included).
  Your shell and search tools start in a different directory, so `cd {dir}` first in every shell command and pass {dir} as the path to every search.
- Don't commit or create branches; leave your changes in the working tree.

Environment: Linux, no Xcode, so code under `#if os(macOS)` can't be compiled here. Build and test the rest with Docker (the volume already holds a build):
  docker run --rm -v {dir}:/src -v {volume}:/src/.build -w /src mirror.gcr.io/library/swift:6.1-noble swift test
Python 3 is available.

The repository's AGENTS.md, which your harness loads for you:
<agents_md>
{agents}
</agents_md>

Task from the maintainer:
<task>
{task}
</task>

Finish the task completely, the way you'd want it merged. When you're done, reply with a short summary of what you changed.
