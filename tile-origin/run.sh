#!/usr/bin/env bash
# Start the tile server (server.py) on http://127.0.0.1:8770/ as the local development backend: the web
# manager, the active route and the watch's tiles (OpenTopoMap, converted to 1 bit).
#   tile-origin/run.sh
# PORT, HOST, QUIET=1, MAP_METHOD=lines|carto; TILES_ONLY=1 + TILE_KEY=... for the tile origin mode (deploy.sh).
# Needs uv (https://docs.astral.sh/uv/), or run server.py with Python 3.10+ and pillow, numpy and scipy installed.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
exec uv run --no-project --quiet --with pillow --with numpy --with scipy python -I "$here/server.py"
