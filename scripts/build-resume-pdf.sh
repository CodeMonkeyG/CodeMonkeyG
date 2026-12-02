#!/usr/bin/env bash
#
# build-resume-pdf.sh
#
# Regenerates the downloadable resume PDFs directly from resume.html so the
# PDF can never drift out of sync with the live site again.
#
# Why this exists:
#   The original PDFs were exported by hand from Google Docs ("Skia/PDF Google
#   Docs Renderer"). That meant the PDF was a separate master that had to be
#   edited separately, and it silently fell out of sync with the HTML. This
#   script makes resume.html the single source of truth.
#
# How it works:
#   1. Serves the repo on a local port (so /assets/... paths resolve).
#   2. Drives headless Chromium's print-to-PDF against resume.html, which
#      applies the @media print stylesheet in the page <head>.
#   3. Copies the result over all three published PDF paths.
#
# Usage:
#   ./scripts/build-resume-pdf.sh
#
# Requirements: chromium (or chrome), python3, poppler-utils (for verification)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${PORT:-8777}"
OUT_TMP="$(mktemp -d)"
PDF_TMP="${OUT_TMP}/resume.pdf"

# Locate a Chromium-family binary.
CHROME=""
for candidate in chromium chromium-browser google-chrome google-chrome-stable brave; do
  if command -v "$candidate" >/dev/null 2>&1; then
    CHROME="$(command -v "$candidate")"
    break
  fi
done
if [[ -z "$CHROME" ]]; then
  echo "ERROR: no chromium/chrome binary found on PATH." >&2
  exit 1
fi

cleanup() {
  # Shut the local server down even if the build fails.
  if [[ -n "${SERVER_PID:-}" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$OUT_TMP"
}
trap cleanup EXIT

echo "==> Serving ${REPO_ROOT} on 127.0.0.1:${PORT}"
# Use --directory rather than a subshell so $! is the python PID itself and
# cleanup kills exactly that process (not a wrapper shell / process group).
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$REPO_ROOT" >/dev/null 2>&1 &
SERVER_PID=$!

# Wait for the server to accept connections before driving the browser.
for _ in $(seq 1 25); do
  if curl -fsS -o /dev/null "http://127.0.0.1:${PORT}/resume.html"; then
    break
  fi
  sleep 0.2
done

echo "==> Rendering resume.html -> PDF via ${CHROME}"
"$CHROME" \
  --headless \
  --disable-gpu \
  --no-sandbox \
  --hide-scrollbars \
  --no-pdf-header-footer \
  --print-to-pdf-no-header \
  --virtual-time-budget=8000 \
  --print-to-pdf="$PDF_TMP" \
  "http://127.0.0.1:${PORT}/resume.html" >/dev/null 2>&1

if [[ ! -s "$PDF_TMP" ]]; then
  echo "ERROR: chromium produced no PDF." >&2
  exit 1
fi

echo "==> Installing PDF to published paths"
# All three paths are publicly reachable, so all three must be regenerated.
install -m 0644 "$PDF_TMP" "${REPO_ROOT}/Giovanni-Alvarez-SSE-Resume.pdf"
install -m 0644 "$PDF_TMP" "${REPO_ROOT}/resume/Giovanni-Alvarez-SSE-Resume.pdf"
install -m 0644 "$PDF_TMP" "${REPO_ROOT}/resume/Giovanni-Alvarez-Forward-Deployed-Engineer.pdf"

# Keep the /resume/ route byte-identical to the top-level resume page.
cp "${REPO_ROOT}/resume.html" "${REPO_ROOT}/resume/index.html"

if command -v pdfinfo >/dev/null 2>&1; then
  echo "==> Result: $(pdfinfo "$PDF_TMP" | awk '/^Pages:/ {print $2}') pages, $(stat -c%s "$PDF_TMP") bytes"
fi

# Guardrail: never publish a resume naming a former employer's customers.
# Add names here if the confidentiality scope ever changes.
BLOCKLIST='Hilton|Starwood|Taj'
if command -v pdftotext >/dev/null 2>&1; then
  if pdftotext -layout "$PDF_TMP" - | grep -qiE "\\b(${BLOCKLIST})\\b"; then
    echo "ERROR: generated PDF contains a blocklisted customer name." >&2
    exit 1
  fi
  echo "==> Confidentiality check passed (no blocklisted customer names)"
fi

echo "==> Done."
