#!/bin/sh
# build-watch.sh - production runner for the CodeMonkeyG blog container.
#
# Replaces the Astro dev server:
#   1. Builds the static site once at startup.
#   2. Publishes the build to /app/_site/blog, which codemonkeyg-nginx serves directly.
#   3. Polls the blog sources every few seconds and rebuilds when anything changes,
#      so saving a Markdown post is enough to publish it (allow roughly 15-30 seconds).
#
# A failed build never replaces the live site; the previous version keeps serving.
# Logs: docker logs -f codemonkeyg-blog

cd /app || exit 1

INTERVAL="${WATCH_INTERVAL:-5}"   # seconds between change checks
# Anything under these paths triggers a rebuild when added, removed or modified.
WATCH_PATHS="src public astro.config.mjs tailwind.config.mjs tailwind.config.cjs tailwind.config.js package.json"

log() { echo "[build-watch $(date -u +%H:%M:%S)] $*"; }

# Install dependencies on first run (same rule the old entrypoint.sh used).
if [ ! -d node_modules ] || [ -z "$(ls -A node_modules 2>/dev/null)" ]; then
  log "installing dependencies..."
  npm install --include=dev || exit 1
fi

# Fingerprint of every watched file: path, size and modification time.
signature() {
  find $WATCH_PATHS -type f -exec stat -c '%n %s %Y' {} + 2>/dev/null | sort | md5sum
}

build_and_publish() {
  log "building..."
  if npx astro build; then
    # Copy into a fresh folder, then swap it in, so visitors never see a half-written site.
    rm -rf _site.new _site.old
    mkdir -p _site.new && cp -a dist _site.new/blog
    [ -d _site ] && mv _site _site.old
    mv _site.new _site
    rm -rf _site.old
    log "published to _site/blog"
  else
    log "BUILD FAILED - previous version is still live"
  fi
}

last="$(signature)"
build_and_publish
log "watching for changes every ${INTERVAL}s"
while sleep "$INTERVAL"; do
  now="$(signature)"
  if [ "$now" != "$last" ]; then
    sleep 2                 # let multi-file saves or syncs finish
    last="$(signature)"
    build_and_publish
  fi
done
