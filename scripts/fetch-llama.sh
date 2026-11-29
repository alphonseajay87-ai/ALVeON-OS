#!/usr/bin/env bash
# Télécharge llama.xcframework (build officiel ggml-org/llama.cpp) dans Frameworks/.
# Usage : scripts/fetch-llama.sh <tag>   ex. scripts/fetch-llama.sh b11429
set -euo pipefail

TAG="${1:?Usage: fetch-llama.sh <tag llama.cpp>}"
URL="https://github.com/ggml-org/llama.cpp/releases/download/${TAG}/llama-${TAG}-xcframework.zip"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "→ Téléchargement ${URL}"
curl -fL --retry 3 -o "$TMP/llama.zip" "$URL"

mkdir -p "$TMP/x"
unzip -q "$TMP/llama.zip" -d "$TMP/x"

FOUND="$(find "$TMP/x" -type d -name 'llama.xcframework' | head -n 1)"
if [ -z "$FOUND" ]; then
  echo "llama.xcframework introuvable dans l'archive" >&2
  find "$TMP/x" -maxdepth 3 >&2
  exit 1
fi

rm -rf "$ROOT/Frameworks/llama.xcframework"
mkdir -p "$ROOT/Frameworks"
cp -R "$FOUND" "$ROOT/Frameworks/llama.xcframework"
echo "→ OK : Frameworks/llama.xcframework (llama.cpp ${TAG})"
