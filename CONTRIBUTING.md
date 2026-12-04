# Contributing

Thanks for looking. Murmur has one maintainer, so small, focused pull requests are the easiest to
take. For anything bigger than a fix, open an issue first so we can agree on the shape. Security
problems go through [SECURITY.md](SECURITY.md), not an issue.

[Build from source](README.md#build-from-source) in the README has the commands; each script's
header lists its options. The core's tests also run on Linux, in Swift's container:
`docker run --rm -v "$PWD":/src -w /src swift:6.1-noble swift test`. Logs go to the unified log:
`log stream --predicate 'process == "Murmur"'`.

CI runs the unit tests on macOS and Linux, builds, signs and inspects the app, opens every window
and state with made-up data (`Murmur --snapshots <folder>`), failing on any that draws nothing or
on CPU use at rest, and runs `scripts/check-repo.py` and `scripts/check-links.py`.
[AGENTS.md](AGENTS.md) lists the few rules that no check catches; they apply to people too.

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
