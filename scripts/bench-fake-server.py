#!/usr/bin/env python3
"""A stand-in for whisper.cpp's whisper-server, for trying the speech benchmark without a model.

It takes whisper-server's arguments, answers GET / when it is up, and answers POST /inference the
way whisper-server does (verbose_json), after a pause in proportion to the audio's length. It
hears nothing: the text is made up ("Synthetic clip of Quilter." for every few seconds of sound),
so only the benchmark's own workings are tested, not accuracy.

    MurmurBench run --server scripts/bench-fake-server.py --models <folder with any ggml-base.en.bin> ...

BENCH_FAKE_RTF sets the pause per second of audio (default 0.02).
"""
import argparse
import http.server
import json
import math
import os
import struct
import time


def audio_of(body: bytes):
    """Duration and RMS level of the WAV file inside a multipart body."""
    start = body.find(b"RIFF")
    data = body.find(b"data", start)
    if start < 0 or data < 0:
        return 0.0, 0.0
    size = struct.unpack("<I", body[data + 4:data + 8])[0]
    pcm = body[data + 8:data + 8 + size]
    count = len(pcm) // 2
    if count == 0:
        return 0.0, 0.0
    samples = struct.unpack(f"<{count}h", pcm[:count * 2])
    rms = math.sqrt(sum(s * s for s in samples[::16]) / max(1, len(samples[::16]))) / 32768
    return count / 16000, rms


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status: int, body: bytes, kind: str):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply(200, b"<html>fake whisper-server</html>", "text/html")

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path != "/inference":
            self.reply(404, b"not found", "text/plain")
            return
        seconds, rms = audio_of(body)
        time.sleep(0.01 + seconds * float(os.environ.get("BENCH_FAKE_RTF", "0.02")))
        if rms < 0.003:
            text = " [BLANK_AUDIO]"
        else:
            text = " Synthetic clip of Quilter." * max(1, round(seconds / 6))
        answer = {"task": "transcribe", "language": "english", "duration": seconds, "text": text,
                  "segments": [{"id": 0, "start": 0.0, "end": seconds, "text": text}]}
        self.reply(200, json.dumps(answer).encode(), "application/json")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("-m", "--model")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("-t", "--threads")
    parser.add_argument("-l", "--language")
    args, _ = parser.parse_known_args()
    print(f"fake whisper-server with {args.model} on {args.host}:{args.port}", flush=True)
    http.server.HTTPServer((args.host, args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
