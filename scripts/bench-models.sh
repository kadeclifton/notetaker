#!/usr/bin/env bash
# Downloads speech models for the benchmark (Bench/README.md) from the same pinned Hugging Face
# revision as the app, and checks each file's SHA-256 against the app's catalog
# (Sources/MurmurCore/WhisperModels.swift, printed by `MurmurBench models`).
#
#   scripts/bench-models.sh <folder> base.en [small.en large-v3-turbo-q5_0 ...]
#
# A model already in the folder with the right hash is kept. Set MURMUR_BENCH to a built
# MurmurBench binary to skip `swift build`.
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ $# -lt 2 ]]; then
    echo "Usage: $0 <folder> <model-id>..." >&2
    exit 2
fi
DIR="$1"
shift
BENCH="${MURMUR_BENCH:-.build/release/MurmurBench}"
if [[ ! -x "$BENCH" ]]; then
    swift build -c release --product MurmurBench >&2
fi
CATALOG="$("$BENCH" models)"

sha256() {
    if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

mkdir -p "$DIR"
for MODEL in "$@"; do
    LINE="$(awk -F'\t' -v id="$MODEL" '$1 == id' <<<"$CATALOG")"
    if [[ -z "$LINE" ]]; then
        echo "$MODEL is not in the app's catalog: $(cut -f1 <<<"$CATALOG" | tr '\n' ' ')" >&2
        exit 1
    fi
    URL="$(cut -f2 <<<"$LINE")"
    EXPECTED="$(cut -f3 <<<"$LINE")"
    if [[ -z "$EXPECTED" ]]; then
        echo "$MODEL has no SHA-256 in the catalog, so it cannot be checked." >&2
        exit 1
    fi
    FILE="$DIR/${URL##*/}"
    if [[ -f "$FILE" && "$(sha256 "$FILE")" == "$EXPECTED" ]]; then
        echo "$MODEL: already in $FILE"
        continue
    fi
    echo "$MODEL: downloading $URL"
    curl -L --fail --silent --show-error --retry 3 --retry-delay 5 -o "$FILE.part" "$URL"
    ACTUAL="$(sha256 "$FILE.part")"
    if [[ "$ACTUAL" != "$EXPECTED" ]]; then
        rm -f "$FILE.part"
        echo "$MODEL: SHA-256 is $ACTUAL, the catalog says $EXPECTED." >&2
        exit 1
    fi
    mv "$FILE.part" "$FILE"
    echo "$MODEL: $EXPECTED matches"
done
