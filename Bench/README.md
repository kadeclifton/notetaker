# Speech benchmark

How accurate and how fast Murmur's transcription is, measured on recorded speech, so that a change
to it comes with numbers. `MurmurBench` runs MurmurCore's own code, not a copy of it:

- `WhisperServerTranscriber` talking to a real `whisper-server` that `WhisperServer.shared` starts;
- `DictationPipeline` as `Config` builds it for dictation (language, vocabulary prompt, voice
  commands, the transcript filters), without cleanup;
- `IncrementalTranscription` fed one second of audio at a time, as the app feeds it while you talk,
  then finished through the pipeline as when you let go of the key.

## In CI

[bench.yml](../.github/workflows/bench.yml) runs on pull requests that change `Sources/MurmurCore`,
`Bench/` or the benchmark's scripts, with the base.en model and every configuration. To measure
small.en and large-v3-turbo, run it by hand: Actions, Speech benchmark, Run workflow. The table goes
in the run's summary; `results.json` with every clip's transcript is in the `bench-results` artifact.

The job builds whisper.cpp for the CPU at the version and commit that
[build-whisper.sh](../scripts/build-whisper.sh) pins for the app, downloads the models from the same
pinned Hugging Face revision as the app and checks their SHA-256 against the app's catalog, builds the
corpus, and runs:

    swift run -c release MurmurBench run --model base.en

## Timings on Linux

CI runs on a shared Linux CPU, without Metal or the Neural Engine. Its timings only compare the
configurations of one run with each other (pieces of 20 s against whole clips, say), and runs with
each other when they ran on the same kind of runner (the table names the CPU). How long a dictation
takes on a Mac needs a run on Apple Silicon.

On Linux the requests to whisper-server go over a plain socket (`LocalHTTPClient`) rather than
URLSession, which there keeps a core busy while it waits for an answer and so slows the server it is
timing. On a Mac the benchmark uses URLSession, like the app.

## On a Mac

    scripts/build-whisper.sh                                  # build/whisper/bin, as the app ships it
    scripts/bench-models.sh build/bench/models base.en
    python3 -m venv build/bench/venv
    build/bench/venv/bin/pip install -r scripts/bench-requirements.txt
    build/bench/venv/bin/python scripts/bench-fetch.py        # build/bench/corpus
    swift run -c release MurmurBench run --server build/whisper/bin/whisper-server --model base.en

`--models ~/.config/murmur/models` uses the models the app downloaded instead, with their Core ML
encoders, so the encoder runs on the Neural Engine as in the app. The benchmark's server uses its own
port (47990) and keeps its log in the results folder, so it does not disturb a running Murmur.

## On Linux

In the Swift container that CI uses:

    docker run --rm -it -v "$PWD":/src -w /src swift:6.1-noble bash
    apt-get update && apt-get install -y cmake ninja-build python3 python3-venv curl
    scripts/bench-build-whisper.sh                            # build/bench/whisper/bin

then the same steps as on a Mac, without `--server`.

To try the benchmark's own workings without a model or downloads, use tones in place of speech and a
stand-in for whisper-server that makes up its answers (any file can stand in for the model):

    build/bench/venv/bin/python scripts/bench-fetch.py --synthetic
    mkdir -p build/bench/models && touch build/bench/models/ggml-base.en.bin
    swift run -c release MurmurBench run --server scripts/bench-fake-server.py

`swift test --filter MurmurBenchTests` tests the scoring, the pacing and the report.

## The corpus

[corpus.json](corpus.json) defines it and [bench-fetch.py](../scripts/bench-fetch.py) builds it. The
speech is the LibriSpeech dev-clean sample that Hugging Face keeps for its own tests
(`hf-internal-testing/librispeech_asr_dummy`, a few dozen utterances of one reader), downloaded as
parquet.

| Kind | What | Why |
|:--|:--|:--|
| short | 16 single utterances of 1 to 20 s, half of them with a name from the vocabulary | a dictated message |
| long | 3 runs of consecutive utterances of one chapter, 60 to 120 s each | long dictation: where pieces matter |
| quiet | 4 utterances turned down by 30 dB | a microphone across the room: the boost |
| noise | 10 s each of silence, room tone, white noise, pink noise, a fan's hum | words made up where nobody spoke |

The vocabulary is the names in corpus.json that the clips say (Quilter, Leighton, Ithaca, ...); the
vocabulary configurations put them in `transcription.vocabulary`, as a user would.

References with case and punctuation come from LibriSpeech-PC (openslr.org/145). Without it (a
mirror down, say) the formatted word error rate shows n/a and nothing else changes.

corpus.json pins the dataset's revision and each file's SHA-256. Until they are filled in, a run looks
them up, uses them, and prints a warning with the values to paste in; the parquet files are checked
against the SHA-256 Hugging Face lists for them either way.

Licenses: LibriSpeech and LibriSpeech-PC are CC BY 4.0 (LibriSpeech: Panayotov, Chen, Povey and
Khudanpur, 2015). The corpus is downloaded on each run and never committed.

## The configurations

[matrix.json](matrix.json) lists them; `--set` picks a named set and `--only` a few by id.

| Id | What it measures |
|:--|:--|
| `whole` | the recording in one request when the key is let go: every short dictation |
| `pieces-20` | the app today: pieces of about 20 s while recording, cut at pauses |
| `pieces-10`, `pieces-5` | shorter pieces: less left at the end, more requests, less context |
| `whole-vocabulary`, `pieces-20-vocabulary` | the vocabulary sent as the prompt |
| `whole-raw`, `whole-trim-boost`, `whole-boost` | the whole-clip path untouched, trimmed and boosted (what the app sent before 0.3.5), or boosted only. The app now trims and doesn't boost: boosting made Whisper write words for noise without lowering the WER |

The incremental path always trims and boosts its pieces the app's way; MurmurCore has no setting to
change that yet.

## The numbers

- **WER**: word error rate over the short, long and quiet clips, weighted by their words, after
  normalizing both texts: lower case, no punctuation, numbers written as words, Mr., Mrs., Dr. and St.
  spelled out. "WER by kind of clip" splits it up.
- **Formatted WER**: the same with case and punctuation kept, against LibriSpeech-PC. Higher than the
  WER by nature; compare it between configurations, not with the WER.
- **Names**: how many times a vocabulary name in the references came out spelled right.
- **Noise words**: words Murmur would have inserted for the noise clips, and in how many of them.
  The app skips a silent recording before transcribing it, and so does the benchmark.
- **RTF**: real-time factor, time spent waiting on whisper-server per second of audio.
- **Release p50, p90**: from the last second of audio (the key let go) to the final text, over the
  speech clips. For a whole clip that is the whole transcription; with pieces, what is left of it.
- **Release, long clips**: the mean for the long clips alone.
- **Requests**: requests sent to whisper-server.

While pieces are transcribed, the audio arrives in real time, as from a microphone. When no piece is
in flight, the wait for the next second of audio changes nothing and is skipped, so a run takes about
as long as the transcribing itself, and the release latency is still what real-time recording gives.
If the requests do not come where `AudioChunker` says they will, the rest of that clip is fed in real
time; the report says when that happened.

## The baseline

`Bench/baseline.json` holds the numbers that later runs are compared with. There is none yet. To
make one, take `results.json` from the `bench-results` artifact of a run on main, and:

    swift run MurmurBench baseline results.json --into Bench/baseline.json

That keeps each model's summary (not the clips) and adds or replaces those models in the file. Once it
exists, the summary shows each number's change, and a change beyond the tolerances in matrix.json
(0.5 points of WER, 5 points of names, 3 noise words, 25% of time) is printed in bold and as a
warning. The check never fails the run.

## Files

- `Bench/Sources/MurmurBenchKit`: scoring, pacing, results, the report and the Linux HTTP client, tested by
  `Bench/Tests/MurmurBenchTests`.
- `Bench/Sources/MurmurBench`: the command line.
- [bench-build-whisper.sh](../scripts/bench-build-whisper.sh),
  [bench-models.sh](../scripts/bench-models.sh), [bench-fetch.py](../scripts/bench-fetch.py) with
  [bench-requirements.txt](../scripts/bench-requirements.txt), and
  [bench-fake-server.py](../scripts/bench-fake-server.py).
