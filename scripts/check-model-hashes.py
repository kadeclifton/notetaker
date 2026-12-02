#!/usr/bin/env python3
"""Checks the speech-model catalog against Hugging Face.

Murmur downloads whisper.cpp's models and Core ML encoders from a fixed revision of
huggingface.co/ggerganov/whisper.cpp and checks each download's SHA-256 before using it
(Sources/MurmurCore/WhisperModels.swift). This script reads that revision and those hashes from the
Swift source, asks Hugging Face's API for the same files at the same revision, and fails if a hash
differs or a file is missing.

A catalog entry without a hash, or a catalog still on "main", is reported with the values to paste
in, without failing. CI runs this in the "Docs and scripts" job.
"""
import json
import pathlib
import re
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Sources/MurmurCore/WhisperModels.swift"
REPO = "ggerganov/whisper.cpp"


def fetch(url: str):
    request = urllib.request.Request(url, headers={"User-Agent": "murmur-ci"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


def encoder_name(model_id: str) -> str:
    """As CoreMLEncoder.path(forModel:): the model's name without a quantization suffix like -q5_0."""
    return f"ggml-{re.sub(r'-q[0-9]_[0-9]$', '', model_id)}-encoder.mlmodelc.zip"


def main() -> int:
    source = CATALOG.read_text()
    base = re.search(r'downloadBase = URL\(string: "https://huggingface\.co/ggerganov/whisper\.cpp/resolve/([^/"]+)/"\)', source)
    if not base:
        print(f"::error::No downloadBase on huggingface.co/{REPO} in {CATALOG.relative_to(ROOT)}.")
        return 1
    revision = base.group(1)

    entries = []
    for call in re.finditer(r"WhisperModelOption\((.*?)\)\n", source, re.S):
        fields = dict(re.findall(r'(\w+): "([^"]*)"', call.group(1)))
        if "id" in fields:
            entries.append(fields)
    if len(entries) < 3:
        print(f"::error::Found {len(entries)} catalog entries in {CATALOG.relative_to(ROOT)}; expected at least 3.")
        return 1

    if revision == "main":
        latest = fetch(f"https://huggingface.co/api/models/{REPO}/revision/main")["sha"]
        print(f"::warning::The catalog downloads from main. Pin it: resolve/{latest}/")
        revision = latest
    tree = fetch(f"https://huggingface.co/api/models/{REPO}/tree/{revision}")
    hashes = {item["path"]: (item.get("lfs") or {}).get("oid") for item in tree}

    failed = False
    for entry in entries:
        for field, name in (("sha256", f"ggml-{entry['id']}.bin"), ("encoderSHA256", encoder_name(entry["id"]))):
            actual = hashes.get(name)
            expected = entry.get(field)
            if actual is None:
                print(f"::error::{name} is not in {REPO} at {revision}.")
                failed = True
            elif expected is None:
                print(f'::warning::{entry["id"]}: no {field}. Add {field}: "{actual}"')
            elif expected != actual:
                print(f"::error::{name}: the catalog says {expected}, Hugging Face says {actual}.")
                failed = True
            else:
                print(f"{name}: {actual} matches.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
