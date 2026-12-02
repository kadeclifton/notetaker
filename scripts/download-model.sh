#!/usr/bin/env bash
# Downloads a whisper.cpp model into ~/.config/murmur/models (or $MURMUR_HOME/models). The setup
# window and Settings → Speech → Speech model download the same three for you:
#
#   scripts/download-model.sh base.en              # "Fastest" (142 MB): short messages, 8 GB Macs
#   scripts/download-model.sh                      # "Balanced", small.en (466 MB): the default
#   scripts/download-model.sh large-v3-turbo-q5_0  # "Most accurate" (547 MB): names, jargon, any language
#
# Other whisper.cpp models (tiny, medium, large-v3, ...) work too: point transcription.whisperCpp.model
# in config.json at the file.
set -euo pipefail

MODEL="${1:-small.en}"
case "$MODEL" in
    tiny|tiny.en|base|base.en|small|small.en|medium|medium.en|large-v3|large-v3-turbo|large-v3-turbo-q5_0|large-v3-turbo-q8_0) ;;
    *) echo "Unknown model '$MODEL'. Try base.en, small.en or large-v3-turbo-q5_0." >&2; exit 1 ;;
esac

DIR="${MURMUR_HOME:-$HOME/.config/murmur}/models"
FILE="$DIR/ggml-$MODEL.bin"
URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-$MODEL.bin"

mkdir -p "$DIR"
if [[ -s "$FILE" ]]; then
    echo "Already have $FILE"
    exit 0
fi
echo "Downloading $URL"
curl -L --fail --progress-bar -o "$FILE.part" "$URL"
mv "$FILE.part" "$FILE"
echo "Saved $FILE"
case "$MODEL" in
    small.en) ;;
    base.en|large-v3-turbo-q5_0) echo "Pick it in Murmur: Settings → Speech → Speech model." ;;
    *) echo "Set \"model\": \"models/ggml-$MODEL.bin\" under transcription.whisperCpp in config.json" ;;
esac
