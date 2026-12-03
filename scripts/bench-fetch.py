#!/usr/bin/env python3
"""Builds the speech benchmark's corpus (Bench/README.md) as Bench/corpus.json describes it.

Downloads a small LibriSpeech sample from Hugging Face as parquet, at a pinned revision and with
SHA-256 checks, decodes it to 16 kHz mono 16-bit WAV, and writes manifest.json for MurmurBench:

  short  single utterances, the length of a dictated message
  long   consecutive utterances of one chapter joined into a minute or two
  quiet  short utterances turned down by 30 dB, like a microphone across the room
  noise  silence, white and pink noise and a fan-like hum, generated: nobody talks in them

References with case and punctuation come from LibriSpeech-PC when it can be downloaded; without
them, the formatted word error rate is left out.

    pip install -r scripts/bench-requirements.txt
    python3 scripts/bench-fetch.py                    # into build/bench/corpus
    python3 scripts/bench-fetch.py --synthetic        # no downloads: tones in place of speech

What Bench/corpus.json does not pin yet (the dataset revision and file hashes) is looked up and
printed as a warning with the value to paste in, as scripts/check-model-hashes.py does.
"""
import argparse
import hashlib
import io
import json
import math
import os
import pathlib
import re
import shutil
import sys
import tarfile
import time
import urllib.error
import urllib.parse
import urllib.request
import wave

ROOT = pathlib.Path(__file__).resolve().parent.parent
RATE = 16_000
USER_AGENT = "murmur-bench"
IN_ACTIONS = os.environ.get("GITHUB_ACTIONS") == "true"


def warn(message: str) -> None:
    print(f"::warning::{message}" if IN_ACTIONS else f"Warning: {message}", flush=True)


def note(message: str) -> None:
    print(message, flush=True)


# MARK: Downloads


def open_url(url: str, timeout: int = 120):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    return urllib.request.urlopen(request, timeout=timeout)


def fetch_json(url: str):
    for attempt in range(4):
        try:
            with open_url(url, timeout=60) as response:
                return json.load(response), response.headers
        except (urllib.error.URLError, TimeoutError) as error:
            if attempt == 3 or (isinstance(error, urllib.error.HTTPError) and error.code in (401, 403, 404)):
                raise
            time.sleep(2 ** attempt)
    raise RuntimeError("unreachable")


def sha256_of(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def download(urls, folder: pathlib.Path, name: str, sha256):
    """Downloads the first of `urls` that answers into folder/name, unless a file with the expected
    hash is already there. Checks the SHA-256 when one is expected; returns the file's hash."""
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / name
    if target.exists() and sha256 and sha256_of(target) == sha256:
        return sha256
    target.unlink(missing_ok=True)
    last_error = None
    for url in urls:
        for attempt in range(3):
            partial = target.with_suffix(target.suffix + ".part")
            try:
                note(f"Downloading {url}")
                with open_url(url, timeout=300) as response, partial.open("wb") as out:
                    shutil.copyfileobj(response, out, 1 << 20)
                partial.replace(target)
                break
            except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
                last_error = error
                partial.unlink(missing_ok=True)
                if isinstance(error, urllib.error.HTTPError) and error.code in (401, 403, 404):
                    break
                time.sleep(2 ** attempt)
        if target.exists():
            break
    if not target.exists():
        raise RuntimeError(f"could not download {name}: {last_error}")
    actual = sha256_of(target)
    if sha256 and actual != sha256:
        target.unlink()
        raise RuntimeError(f"{name}: SHA-256 is {actual}, expected {sha256}")
    return actual


# MARK: Speech from Hugging Face


def hf_api(path: str):
    return fetch_json(f"https://huggingface.co/api/datasets/{path}")[0]


def hf_tree(repo: str, revision: str):
    """Every file at that revision, with its LFS SHA-256 when it has one. Follows the Link header
    when the listing comes in pages."""
    url = f"https://huggingface.co/api/datasets/{repo}/tree/{revision}?recursive=true"
    files = {}
    while url:
        items, headers = fetch_json(url)
        for item in items:
            if item.get("type") == "file":
                files[item["path"]] = (item.get("lfs") or {}).get("oid")
        match = re.search(r'<([^>]+)>;\s*rel="next"', headers.get("Link", "") or "")
        url = match.group(1) if match else None
    return files


def parquet_files(spec):
    """(revision, {path: sha256}) of the parquet files for the config and split. Pinned values
    from corpus.json are used as they are; anything missing is looked up and printed to pin."""
    repo = spec["dataset"]
    revision = spec.get("revision")
    pinned = spec.get("files") or {}
    if revision and pinned and all(pinned.values()):
        return revision, pinned

    def matching(files):
        found = {}
        for path, oid in files.items():
            words = re.split(r"[/_.-]", path)
            if path.endswith(".parquet") and spec["config"] in words and spec["split"] in words:
                found[path] = oid
        return found

    if not revision:
        revision = hf_api(f"{repo}/revision/main")["sha"]
        warn(f"Bench/corpus.json does not pin the dataset. Pin it: \"revision\": \"{revision}\"")
    found = matching(hf_tree(repo, revision))
    if not found and not spec.get("revision"):
        # Datasets without parquet files of their own get them from Hugging Face's conversion branch.
        branch = urllib.parse.quote("refs/convert/parquet", safe="")
        revision = hf_api(f"{repo}/revision/{branch}")["sha"]
        warn(f"{repo} has no parquet files on main; using its parquet conversion. Pin it: \"revision\": \"{revision}\"")
        found = matching(hf_tree(repo, revision))
    if not found:
        raise RuntimeError(f"no parquet files for {spec['config']}/{spec['split']} in {repo} at {revision}")
    for path, oid in found.items():
        if pinned.get(path):
            found[path] = pinned[path]
        elif not oid:
            warn(f"{path} has no SHA-256 on Hugging Face; it is checked after the download instead.")
    return revision, found


def decode(audio):
    """A Hugging Face Audio value (encoded bytes, or an array) as float32 samples at 16 kHz mono."""
    import numpy as np
    import soundfile

    if isinstance(audio, dict) and audio.get("bytes"):
        samples, rate = soundfile.read(io.BytesIO(audio["bytes"]), dtype="float32", always_2d=True)
        samples = samples.mean(axis=1)
    elif isinstance(audio, dict) and audio.get("array") is not None:
        samples, rate = np.asarray(audio["array"], dtype=np.float32), audio.get("sampling_rate", RATE)
    else:
        raise RuntimeError("an audio value has no embedded bytes; this script needs parquet with the audio inside")
    if rate != RATE:
        positions = np.arange(0, len(samples) * RATE / rate) * rate / RATE
        samples = np.interp(positions, np.arange(len(samples)), samples).astype(np.float32)
    return samples


def load_rows(paths):
    import pyarrow.parquet as pq

    rows = []
    for path in paths:
        for row in pq.read_table(path).to_pylist():
            utterance = str(row.get("id") or pathlib.PurePath(str(row.get("file") or "")).stem)
            samples = decode(row["audio"])
            rows.append({
                "id": utterance,
                "chapter": "-".join(utterance.split("-")[:2]),
                "text": " ".join(str(row["text"]).split()),
                "samples": samples,
                "seconds": len(samples) / RATE,
            })
    rows.sort(key=lambda row: row["id"])
    return rows


def synthetic_rows():
    """Tones shaped like syllables, three 'chapters' of them, for trying the scripts without
    downloading anything. The references are made up: the word error rate means nothing."""
    import numpy as np

    rng = np.random.default_rng(7)
    rows = []
    for chapter in range(1, 4):
        for index in range(12):
            seconds = 4 + 6 * rng.random()
            t = np.arange(int(seconds * RATE)) / RATE
            pitch = 110 + 60 * rng.random()
            voice = sum(np.sin(2 * math.pi * pitch * k * t) / k for k in range(1, 6))
            syllables = np.clip(np.sin(2 * math.pi * 4 * t), 0, None)
            samples = (0.1 * voice * syllables).astype(np.float32)
            samples[: RATE // 4] = 0
            samples[-RATE // 4:] = 0
            utterance = f"9000-{chapter}-{index:04d}"
            rows.append({"id": utterance, "chapter": f"9000-{chapter}", "text": f"SYNTHETIC CLIP {index} OF QUILTER",
                         "samples": samples, "seconds": seconds})
    return rows


# MARK: References with case and punctuation


def formatted_references(spec, downloads: pathlib.Path):
    """Utterance id → text with case and punctuation, from LibriSpeech-PC's manifests. Empty when
    they cannot be had: the formatted word error rate is then left out, not the benchmark."""
    try:
        actual = download(spec["urls"], downloads, "librispeech-pc-manifests.tar.gz", spec.get("sha256"))
    except Exception as error:  # noqa: BLE001 - optional source
        warn(f"No formatted references ({error}); the formatted word error rate is left out.")
        return {}
    if not spec.get("sha256"):
        warn(f"Bench/corpus.json does not pin LibriSpeech-PC. Pin it: \"sha256\": \"{actual}\"")
    references = {}
    with tarfile.open(downloads / "librispeech-pc-manifests.tar.gz", "r:gz") as archive:
        for member in archive:
            if not member.isfile() or spec["split"] not in member.name or not member.name.endswith((".json", ".jsonl")):
                continue
            for line in archive.extractfile(member).read().decode("utf-8").splitlines():
                try:
                    entry = json.loads(line)
                except json.JSONDecodeError:
                    continue
                path = str(entry.get("audio_filepath") or entry.get("audio_file") or entry.get("path") or "")
                match = re.search(r"(\d+-\d+-\d+)", os.path.basename(path))
                if match and isinstance(entry.get("text"), str):
                    references[match.group(1)] = " ".join(entry["text"].split())
    if not references:
        warn(f"LibriSpeech-PC has no {spec['split']} entries in a shape this script reads; "
             "the formatted word error rate is left out.")
    return references


# MARK: Choosing and making the clips


def has_term(text: str, term: str) -> bool:
    return re.search(r"\b" + re.escape(term.upper()) + r"('S)?\b", text.upper()) is not None


def spread(items, count):
    """`count` items evenly spaced through `items` (all of them when there are fewer)."""
    if count >= len(items):
        return list(items)
    return [items[int(index * len(items) / count)] for index in range(count)]


def select(rows, selection, terms):
    long_spec, short_spec, quiet_spec = selection["long"], selection["short"], selection["quiet"]
    chapters = {}
    for row in rows:
        chapters.setdefault(row["chapter"], []).append(row)
    used = set()
    long_clips = []
    for chapter in sorted(chapters):
        if len(long_clips) >= long_spec["count"]:
            break
        parts, total = [], 0.0
        for row in chapters[chapter]:
            added = row["seconds"] + (long_spec["gapSeconds"] if parts else 0)
            if total + added > long_spec["maxSeconds"]:
                break
            parts.append(row)
            total += added
            if total >= long_spec["minSeconds"]:
                break
        if total >= long_spec["minSeconds"]:
            long_clips.append(parts)
            used.update(row["id"] for row in parts)

    candidates = [row for row in rows if row["id"] not in used
                  and short_spec["minSeconds"] <= row["seconds"] <= short_spec["maxSeconds"]]
    # Half the short clips have a name from the vocabulary in them, where there are enough.
    named = [row for row in candidates if any(has_term(row["text"], term) for term in terms)]
    short = named[: short_spec["count"] // 2]
    taken = {row["id"] for row in short}
    short += spread([row for row in candidates if row["id"] not in taken], short_spec["count"] - len(short))
    taken = {row["id"] for row in short}
    quiet = spread([row for row in candidates if row["id"] not in taken], quiet_spec["count"])
    if len(quiet) < quiet_spec["count"]:
        # Too few utterances left: turn some of the short ones down as well.
        quieted = {row["id"] for row in quiet}
        quiet += spread([row for row in short if row["id"] not in quieted], quiet_spec["count"] - len(quiet))
    by_id = lambda row: row["id"]  # noqa: E731
    return long_clips, sorted(short, key=by_id), sorted(quiet, key=by_id)


def scaled_to(samples, level_db):
    import numpy as np

    rms = float(np.sqrt(np.mean(np.square(samples, dtype=np.float64))))
    return samples if rms == 0 else samples * (10 ** (level_db / 20) / rms)


def pink(rng, count):
    import numpy as np

    spectrum = rng.standard_normal(count // 2 + 1) + 1j * rng.standard_normal(count // 2 + 1)
    frequencies = np.arange(count // 2 + 1, dtype=np.float64)
    frequencies[0] = 1
    return np.fft.irfft(spectrum / np.sqrt(frequencies), count)


def noise_clip(spec, rng):
    import numpy as np

    count = int(spec["seconds"] * RATE)
    kind = spec["type"]
    if kind == "silence":
        return np.zeros(count, dtype=np.float32)
    if kind == "white":
        samples = rng.standard_normal(count)
    elif kind == "pink":
        samples = pink(rng, count)
    elif kind == "hum":
        # A fan: the blade tone and its harmonics, wobbling a little, over broadband rumble.
        t = np.arange(count) / RATE
        tone = sum(amplitude * np.sin(2 * math.pi * spec["frequency"] * harmonic * t + rng.random() * 2 * math.pi)
                   for harmonic, amplitude in ((1, 1.0), (2, 0.5), (3, 0.3), (4, 0.15)))
        tone *= 1 + 0.1 * np.sin(2 * math.pi * 0.7 * t)
        samples = scaled_to(tone, -3) + scaled_to(pink(rng, count), -9)
    else:
        raise RuntimeError(f"unknown noise type {kind}")
    return np.clip(scaled_to(samples, spec["levelDb"]), -1, 1).astype(np.float32)


def write_wav(path: pathlib.Path, samples) -> str:
    import numpy as np

    pcm = np.clip(np.round(np.nan_to_num(samples) * 32767), -32768, 32767).astype("<i2")
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(pcm.tobytes())
    return sha256_of(path)


# MARK: Main


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--corpus", default=str(ROOT / "Bench/corpus.json"), help="the corpus definition")
    parser.add_argument("--out", default=str(ROOT / "build/bench/corpus"), help="where manifest.json and audio/ go")
    parser.add_argument("--synthetic", action="store_true", help="tones in place of speech; no downloads")
    parser.add_argument("--parquet", nargs="+", help="read these parquet files instead of downloading")
    parser.add_argument("--no-formatted", action="store_true", help="skip the references with case and punctuation")
    args = parser.parse_args()

    import numpy as np

    spec = json.loads(pathlib.Path(args.corpus).read_text())
    out = pathlib.Path(args.out)
    downloads = out / "downloads"
    audio = out / "audio"
    shutil.rmtree(audio, ignore_errors=True)
    audio.mkdir(parents=True)

    speech = spec["speech"]
    if args.synthetic:
        source = "synthetic tones (for trying the scripts; not speech)"
        rows = synthetic_rows()
    else:
        source = speech["name"]
        if args.parquet:
            paths = [pathlib.Path(path) for path in args.parquet]
        else:
            revision, files = parquet_files(speech)
            paths = []
            for path, sha256 in sorted(files.items()):
                url = f"https://huggingface.co/datasets/{speech['dataset']}/resolve/{revision}/{path}"
                actual = download([url], downloads, path.replace("/", "__"), sha256)
                if not (speech.get("files") or {}).get(path):
                    warn(f"Bench/corpus.json does not pin {path}. Pin it: \"files\": {{\"{path}\": \"{actual}\"}}")
                paths.append(downloads / path.replace("/", "__"))
            source += f", revision {revision}"
        rows = load_rows(paths)
    if not rows:
        raise RuntimeError("the dataset has no rows")
    note(f"{len(rows)} utterances, {sum(row['seconds'] for row in rows):.0f} s")

    formatted = {} if args.synthetic or args.no_formatted else formatted_references(spec["formatted"], downloads)
    terms = spec.get("vocabulary", [])
    long_clips, short, quiet = select(rows, spec["selection"], terms)
    if not short or not long_clips:
        raise RuntimeError(f"picked {len(short)} short and {len(long_clips)} long clips; the dataset is too small")

    clips = []

    def add(clip_id, kind, samples, parts, **extra):
        file = f"audio/{clip_id}.wav"
        clip = {"id": clip_id, "file": file, "kind": kind,
                "reference": " ".join(row["text"] for row in parts),
                "seconds": round(len(samples) / RATE, 3), "sources": [row["id"] for row in parts]}
        texts = [formatted.get(row["id"]) for row in parts]
        if parts and all(texts):
            clip["formattedReference"] = " ".join(texts)
        clip.update(extra)
        clip["sha256"] = write_wav(out / file, samples)
        clips.append(clip)

    for row in short:
        add(f"short-{row['id']}", "short", row["samples"], [row])
    gap = np.zeros(int(spec["selection"]["long"]["gapSeconds"] * RATE), dtype=np.float32)
    for parts in long_clips:
        joined = np.concatenate([piece for row in parts for piece in (gap, row["samples"])][1:])
        add(f"long-{parts[0]['id']}", "long", joined, parts)
    gain = spec["selection"]["quiet"]["gainDb"]
    for row in quiet:
        add(f"quiet-{row['id']}", "quiet", row["samples"] * (10 ** (gain / 20)), [row], gainDb=gain)
    rng = np.random.default_rng(spec.get("seed", 0))
    for noise in spec["noise"]:
        add(f"noise-{noise['id']}", "noise", noise_clip(noise, rng), [], noise=noise)

    spoken = " ".join(clip["reference"] for clip in clips)
    vocabulary = [term for term in terms if has_term(spoken, term)]
    missing = [term for term in terms if term not in vocabulary]
    if missing:
        note(f"Names in Bench/corpus.json that no clip says, left out of the prompt: {', '.join(missing)}")
    if not vocabulary:
        warn("No clip says a name from the vocabulary; the vocabulary configurations measure nothing.")

    manifest = {"version": 1, "source": source, "vocabulary": vocabulary, "clips": clips}
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    kinds = {}
    for clip in clips:
        kinds.setdefault(clip["kind"], []).append(clip["seconds"])
    summary = ", ".join(f"{len(seconds)} {kind} ({sum(seconds):.0f} s)" for kind, seconds in kinds.items())
    with_formatted = sum(1 for clip in clips if "formattedReference" in clip)
    note(f"Wrote {out / 'manifest.json'}: {summary}; {with_formatted} with formatted references; "
         f"vocabulary: {', '.join(vocabulary) or 'none'}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except RuntimeError as error:
        print(f"::error::{error}" if IN_ACTIONS else f"bench-fetch: {error}", file=sys.stderr)
        sys.exit(1)
