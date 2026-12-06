#!/usr/bin/env bash
# Deploy the instinct-map Worker. Everything comes from the environment:
#   CLOUDFLARE_API_TOKEN   required: used by wrangler (Workers Scripts, D1 edit; Workers Routes if you use a
#                          custom domain route)
#   CLOUDFLARE_ACCOUNT_ID  optional: needed when the token can see more than one account
#   TILE_ORIGIN_KEY        optional: pushed as the Worker secret TILE_ORIGIN_KEY (on stdin, never printed)
# Steps: check wrangler.toml, apply the D1 migrations (remote), bundle the web UI, `wrangler deploy`, secret.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${CLOUDFLARE_API_TOKEN:?set CLOUDFLARE_API_TOKEN (a Cloudflare API token for wrangler)}"
export CLOUDFLARE_API_TOKEN
export WRANGLER_SEND_METRICS=false

if grep -q 'REPLACE_WITH_YOUR_D1_ID' wrangler.toml; then
    echo 'wrangler.toml: set database_id (npx wrangler d1 create instinct-map-db prints it)' >&2
    exit 1
fi
if grep -qE '^(ACCESS_TEAM_DOMAIN|ACCESS_AUD)\s*=\s*""' wrangler.toml; then
    echo 'warning: ACCESS_TEAM_DOMAIN / ACCESS_AUD are empty in wrangler.toml - the Worker will answer 401 to everything' >&2
fi

echo '==> D1 migrations'
npx wrangler d1 migrations apply DB --remote
echo '==> Web UI bundle'
npm run build:ui
echo '==> Deploy'
npx wrangler deploy
if [[ -n ${TILE_ORIGIN_KEY:-} ]]; then
    echo '==> Secret TILE_ORIGIN_KEY'
    printf '%s' "$TILE_ORIGIN_KEY" | npx wrangler secret put TILE_ORIGIN_KEY
fi
echo 'Done.'
