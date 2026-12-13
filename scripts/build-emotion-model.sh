#!/usr/bin/env bash
# Builds the emotion matcher's Core ML model (HSEmotion.mlpackage) into OUT_DIR from the pinned weights, HSEmotion's
# enet_b0_8_best_vgaf.onnx, downloaded once and checked against the SHA-256 in scripts/emotion/emotion_common.py.
# Nothing large is committed; scripts/build-app.sh calls this and compiles the result into the bundle.
#
# Usage:  scripts/build-emotion-model.sh [OUT_DIR]          (default build/EmotionModel)
#
# Environment (optional):
#   PYTHON                 a Python 3.10–3.12 (default: python3.12, python3.11, python3.10, then python3)
#   EMOTION_WEIGHTS_DIR    where the downloaded weights are kept (default build/.emotion-weights)
#   EMOTION_VENV           the tools' virtual environment (default build/.emotion-venv)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/build/EmotionModel}"
WEIGHTS="${EMOTION_WEIGHTS_DIR:-$ROOT/build/.emotion-weights}"
VENV="${EMOTION_VENV:-$ROOT/build/.emotion-venv}"
REQUIREMENTS="$ROOT/scripts/emotion/requirements.txt"

log() { printf '==> %s\n' "$*"; }

python_ok() {
  "$1" -c 'import sys; sys.exit(0 if (3, 10) <= sys.version_info[:2] <= (3, 12) else 1)' 2>/dev/null
}

PY="${PYTHON:-}"
if [[ -z "$PY" ]]; then
  for candidate in python3.12 python3.11 python3.10 python3; do
    if command -v "$candidate" >/dev/null && python_ok "$candidate"; then PY="$candidate"; break; fi
  done
fi
if [[ -z "$PY" ]] || ! python_ok "$PY"; then
  echo "error: the emotion model needs Python 3.10–3.12 (set PYTHON)" >&2
  exit 1
fi

# The tools' environment, made again when the pinned requirements change.
STAMP="$VENV/.requirements"
if [[ ! -x "$VENV/bin/python" ]] || ! cmp -s "$REQUIREMENTS" "$STAMP"; then
  log "Installing the model tools into $VENV"
  rm -rf "$VENV"
  "$PY" -m venv "$VENV"
  "$VENV/bin/python" -m pip install --quiet --upgrade pip
  "$VENV/bin/python" -m pip install --quiet -r "$REQUIREMENTS"
  cp "$REQUIREMENTS" "$STAMP"
fi

log "Converting the emotion model into $OUT"
"$VENV/bin/python" -I "$ROOT/scripts/emotion/convert_model.py" --weights "$WEIGHTS" --out "$OUT"
log "Emotion model: $(du -sh "$OUT" | cut -f1) in $OUT"
