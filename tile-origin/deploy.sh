#!/usr/bin/env bash
# Deploy the tile origin (server.py, tiles only) to a Debian/Ubuntu server, behind a Cloudflare Tunnel.
#   VPS_HOST=root@your-server TILE_KEY=... TUNNEL_TOKEN=... tile-origin/deploy.sh
#
# No open ports: the tile server listens on 127.0.0.1:8770 only, and cloudflared connects *out* to
# Cloudflare; the Worker reaches it through the tunnel at its TILE_ORIGIN hostname, sending the shared key
# (X-Tile-Key = the Worker's secret TILE_ORIGIN_KEY). No Docker: the distribution's Python packages and two
# systemd services:
#   instinct-tiles.service     user instinct-tiles, code /opt/instinct-tiles, cache /var/cache/instinct-tiles,
#                              secrets /etc/instinct-tiles.env (root, 600); capped at 300 MB and 80 % CPU
#   instinct-tunnel.service    cloudflared, DynamicUser, token in /etc/instinct-tunnel.env (root, 600)
# From the environment:
#   VPS_HOST        ssh destination, e.g. root@203.0.113.10 (required)
#   VPS_SSH_KEY     ssh identity file (optional)
#   TILE_KEY        the shared key (required to start the tile server)
#   TUNNEL_TOKEN    the Cloudflare Tunnel's connector token (required to start the tunnel)
#   WARM_BASE, CF_ACCESS_CLIENT_ID, CF_ACCESS_CLIENT_SECRET   optional: warm the tiles along the active route
#                   through the Worker (warm.py), e.g. WARM_BASE=https://map.example.com
# Without TILE_KEY or TUNNEL_TOKEN the code and packages are installed but that service is not started.
# Touches nothing else on the server (web server, firewall, VPN).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
HOST="${VPS_HOST:?set VPS_HOST, e.g. root@203.0.113.10}"
ssh_opts=()
[[ -n ${VPS_SSH_KEY:-} ]] && ssh_opts=(-i "$VPS_SSH_KEY" -o IdentitiesOnly=yes)
ssh_vps() { ssh "${ssh_opts[@]}" "$HOST" "$@"; }

echo "== code -> /opt/instinct-tiles"
tar -C "$here" -cf - server.py convert.py fontcode.py gpx.py rotation.py warm.py |
    ssh_vps 'set -e; mkdir -p /opt/instinct-tiles.new && tar -C /opt/instinct-tiles.new -xf - &&
             rm -rf /opt/instinct-tiles && mv /opt/instinct-tiles.new /opt/instinct-tiles &&
             chown -R root:root /opt/instinct-tiles && chmod -R a+rX,go-w /opt/instinct-tiles'

echo "== packages, user, services"
ssh_vps 'bash -s' <<'REMOTE'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
need=()
for p in python3-numpy python3-scipy python3-pil; do dpkg -s "$p" >/dev/null 2>&1 || need+=("$p"); done
if ! command -v cloudflared >/dev/null; then
    mkdir -p --mode=0755 /usr/share/keyrings
    curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
        >/etc/apt/sources.list.d/cloudflared.list
    need+=(cloudflared)
fi
if ((${#need[@]})); then
    apt-get update -q -o DPkg::Lock::Timeout=300
    apt-get install -y -q --no-install-recommends -o DPkg::Lock::Timeout=300 "${need[@]}"
fi
id instinct-tiles >/dev/null 2>&1 || useradd --system --home-dir /nonexistent --no-create-home --shell /usr/sbin/nologin instinct-tiles
install -d -o instinct-tiles -g instinct-tiles -m 0750 /var/cache/instinct-tiles

cat >/etc/systemd/system/instinct-tiles.service <<'UNIT'
[Unit]
Description=Instinct map tile origin (127.0.0.1:8770, reached through instinct-tunnel)
After=network-online.target
Wants=network-online.target
ConditionPathExists=/etc/instinct-tiles.env

[Service]
User=instinct-tiles
Group=instinct-tiles
EnvironmentFile=/etc/instinct-tiles.env
Environment=HOST=127.0.0.1 PORT=8770 TILES_ONLY=1 MAP_SOURCE=otm QUIET=1 TILE_CACHE=/var/cache/instinct-tiles
ExecStart=/usr/bin/python3 -I /opt/instinct-tiles/server.py
Restart=on-failure
RestartSec=5
# other services on the host come first
Nice=10
CPUQuota=80%
MemoryMax=300M
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ReadWritePaths=/var/cache/instinct-tiles
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
LockPersonality=yes

[Install]
WantedBy=multi-user.target
UNIT

cat >/etc/systemd/system/instinct-tunnel.service <<'UNIT'
[Unit]
Description=Cloudflare Tunnel for the Instinct map tile origin (outbound only)
After=network-online.target instinct-tiles.service
Wants=network-online.target
ConditionPathExists=/etc/instinct-tunnel.env

[Service]
DynamicUser=yes
EnvironmentFile=/etc/instinct-tunnel.env
# the tunnel's own routing: everything to the tile server (the dashboard may add a public hostname rule,
# which then takes over; tunnel-dns.sh made the DNS record)
Environment=TUNNEL_URL=http://localhost:8770
ExecStart=/usr/bin/cloudflared --no-autoupdate tunnel run
Restart=on-failure
RestartSec=5
Nice=5
MemoryMax=200M
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
REMOTE

echo "== secrets"
if [[ -n ${TILE_KEY:-} ]]; then
    {
        printf 'TILE_KEY=%s\n' "$TILE_KEY"
        if [[ -n ${WARM_BASE:-} && -n ${CF_ACCESS_CLIENT_ID:-} && -n ${CF_ACCESS_CLIENT_SECRET:-} ]]; then
            printf 'WARM_BASE=%s\nCF_ACCESS_CLIENT_ID=%s\nCF_ACCESS_CLIENT_SECRET=%s\n' \
                "$WARM_BASE" "$CF_ACCESS_CLIENT_ID" "$CF_ACCESS_CLIENT_SECRET"
        fi
    } | ssh_vps 'umask 077; cat >/etc/instinct-tiles.env.new && mv /etc/instinct-tiles.env.new /etc/instinct-tiles.env'
    ssh_vps 'systemctl enable --quiet instinct-tiles && systemctl restart instinct-tiles'
    echo "instinct-tiles: started"
else
    echo "no TILE_KEY: the tile server is installed, not started" >&2
fi
if [[ -n ${TUNNEL_TOKEN:-} ]]; then
    # a tunnel (connector) token is base64 JSON {"a": account, "t": tunnel id, "s": secret}; an API token is not
    if ! printf '%s' "$TUNNEL_TOKEN" | python3 -c 'import base64, json, sys
d = json.loads(base64.b64decode(sys.stdin.read().strip() + "=="))
sys.exit(0 if {"a", "t", "s"} <= set(d) else 1)' 2>/dev/null; then
        echo "TUNNEL_TOKEN is not a tunnel token (an API token?); the tunnel is not started" >&2
        exit 1
    fi
    printf 'TUNNEL_TOKEN=%s\n' "$TUNNEL_TOKEN" |
        ssh_vps 'umask 077; cat >/etc/instinct-tunnel.env.new && mv /etc/instinct-tunnel.env.new /etc/instinct-tunnel.env'
    ssh_vps 'systemctl enable --quiet instinct-tunnel && systemctl restart instinct-tunnel'
    echo "instinct-tunnel: started"
else
    echo "no TUNNEL_TOKEN: the tunnel is installed, not started" >&2
fi

echo "== status"
ssh_vps 'systemctl is-active instinct-tiles instinct-tunnel || true;
         curl -s -m 5 http://127.0.0.1:8770/health || echo "(tile server not answering)"; echo;
         ss -ltn "sport = :8770" | tail -n +2'
