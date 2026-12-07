#!/usr/bin/env bash
# Compare the companion (android/core) with tile-origin/server.py, see parity.py.
#   android/tools/parity.sh [gpx ...]      default: tile-origin/data/routes/*.gpx
# The companion's dev server runs on 127.0.0.1:8772 with its own data in a temp dir; the source tiles of
# tile-origin/cache/otm are copied in (both read the same pixels), new ones are downloaded once into it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
tmp=$(mktemp -d)
stop() { # the dev server runs in Gradle's daemon, not as a child of this script: stop it by its port
    local pid; pid=$(ss -ltnpH "sport = :8772" | grep -o 'pid=[0-9]*' | cut -d= -f2 || true)
    [[ -n $pid ]] && kill $pid
    rm -rf "$tmp"
}
trap stop EXIT
mkdir -p "$tmp/tiles"
[[ -d $root/tile-origin/cache/otm ]] && cp -r "$root/tile-origin/cache/otm" "$tmp/tiles/"
export JAVA_HOME=${JAVA_HOME:-$HOME/Android/jdk-21}
(cd "$root/android" && DATA=$tmp PORT=8772 ./gradlew -q :core:devServer >"$tmp/dev.log" 2>&1) &
for _ in $(seq 120); do curl -sf http://127.0.0.1:8772/health >/dev/null && break; sleep 1; done
(( $# )) || set -- "$root"/tile-origin/data/routes/*.gpx
MAPSERVER=$root/tile-origin TILE_CACHE=$tmp/tiles MAP_SOURCE=otm COMPANION=http://127.0.0.1:8772 \
    uv run --no-project --quiet --with pillow --with numpy --with scipy python -I "$here/parity.py" "$@"
