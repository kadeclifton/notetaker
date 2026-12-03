#!/usr/bin/env bash
# Builds whisper.cpp's whisper-server on Linux for the speech benchmark (Bench/README.md), at the
# version and commit that scripts/build-whisper.sh pins for the app. CPU only: no Core ML or Metal.
#
#   scripts/bench-build-whisper.sh          # into build/bench/whisper/bin
#   scripts/bench-build-whisper.sh <dir>    # into <dir>/bin
#
# Needs git, cmake and a C/C++ compiler (gcc or clang). On a Mac, use scripts/build-whisper.sh
# instead: it builds the same version with Core ML and Metal, as the app ships it.
set -euo pipefail

cd "$(dirname "$0")/.."
pinned() { sed -n "s/^$1=\"\(.*\)\"$/\1/p" scripts/build-whisper.sh; }
VERSION="$(pinned PINNED_VERSION)"
COMMIT="$(pinned PINNED_COMMIT)"
if [[ -z "$VERSION" || -z "$COMMIT" ]]; then
    echo "scripts/build-whisper.sh has no PINNED_VERSION or PINNED_COMMIT line." >&2
    exit 1
fi
OUT="$(mkdir -p "${1:-build/bench/whisper}" && cd "${1:-build/bench/whisper}" && pwd)"
SRC="$OUT/src"

if [[ -x "$OUT/bin/whisper-server" && "$(cat "$OUT/VERSION" 2>/dev/null)" == "$VERSION $COMMIT" ]]; then
    echo "whisper.cpp $VERSION already built in $OUT/bin"
    exit 0
fi

rm -rf "$SRC" "${OUT:?}/bin"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$VERSION" https://github.com/ggml-org/whisper.cpp "$SRC"
if [[ "$(git -C "$SRC" rev-parse HEAD)" != "$COMMIT" ]]; then
    echo "whisper.cpp $VERSION is commit $(git -C "$SRC" rev-parse HEAD), not the pinned $COMMIT." >&2
    exit 1
fi

# The Swift image has clang but no cc or gcc.
if ! command -v cc >/dev/null && ! command -v gcc >/dev/null && command -v clang >/dev/null; then
    export CC=clang CXX=clang++
fi
GENERATOR=()
if command -v ninja >/dev/null; then GENERATOR=(-G Ninja); fi

# GGML_NATIVE=OFF: a fixed instruction set (AVX2 on x86), so a cached build runs on whichever
# runner CPU the next job gets, and timings compare across runs. No OpenMP: ggml's own thread
# pool needs no extra library.
cmake -S "$SRC" -B "$SRC/build" "${GENERATOR[@]}" -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_CCACHE=OFF \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_SDL2=OFF -DWHISPER_CURL=OFF >/dev/null
cmake --build "$SRC/build" --config Release -j "$(nproc 2>/dev/null || echo 4)" --target whisper-server >/dev/null

mkdir -p "$OUT/bin"
cp "$SRC/build/bin/whisper-server" "$OUT/bin/"
echo "$VERSION $COMMIT" >"$OUT/VERSION"
rm -rf "$SRC"

HELP="$("$OUT/bin/whisper-server" --help 2>&1 || true)"
grep -q -- "--port" <<<"$HELP" || { echo "whisper-server does not run: $HELP" >&2; exit 1; }
echo "Built whisper.cpp $VERSION (CPU) in $OUT/bin"
