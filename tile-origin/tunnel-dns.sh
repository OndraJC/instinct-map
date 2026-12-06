#!/usr/bin/env bash
# Point the tile origin's hostname at the server's Cloudflare Tunnel (once, or again to check):
#   CLOUDFLARE_API_TOKEN=... tile-origin/tunnel-dns.sh <account id> <tunnel id> <hostname> <zone>
#   e.g. ... tunnel-dns.sh 0123abcd... 89ef... tiles-origin.example.com example.com
# (account and tunnel id are in the tunnel token: not secret; deploy.sh's server has them in
# /etc/instinct-tunnel.env)
# - a proxied CNAME <hostname> -> <tunnel id>.cfargotunnel.com on the zone
# - the tunnel's routing: <hostname> -> http://localhost:8770, everything else 404
# The API token needs Zone DNS Edit on the zone and Account Cloudflare Tunnel Edit. Prints statuses only.
set -euo pipefail
ACCOUNT=${1:?account id}
TUNNEL=${2:?tunnel id}
HOSTNAME_=${3:?hostname, e.g. tiles-origin.example.com}
ZONE_NAME=${4:?zone, e.g. example.com}
SERVICE=http://localhost:8770
TOKEN=${CLOUDFLARE_API_TOKEN:?set CLOUDFLARE_API_TOKEN}
api() {  # method path [json body] -> response body (JSON)
    local auth="Authorization: Bearer $TOKEN"
    curl -s -X "$1" "https://api.cloudflare.com/client/v4$2" -H "$auth" -H "Content-Type: application/json" \
        ${3:+--data "$3"}
}
ok() { python3 -c 'import json,sys; d=json.load(sys.stdin); print("ok" if d.get("success") else "fail: " + "; ".join(e.get("message", "") for e in d.get("errors", [])))'; }

echo "== zone $ZONE_NAME"
zone=$(api GET "/zones?name=$ZONE_NAME" | python3 -c 'import json,sys; r=json.load(sys.stdin).get("result") or []; print(r[0]["id"] if r else "")')
[[ -n $zone ]] || { echo "the token cannot see the zone $ZONE_NAME" >&2; exit 1; }

echo "== DNS $HOSTNAME_ -> $TUNNEL.cfargotunnel.com"
existing=$(api GET "/zones/$zone/dns_records?name=$HOSTNAME_" | python3 -c 'import json,sys; r=json.load(sys.stdin).get("result") or []; print(" ".join(",".join([x["id"], x["type"], x["content"]]) for x in r))')
target="$TUNNEL.cfargotunnel.com"
if [[ -z $existing ]]; then
    api POST "/zones/$zone/dns_records" \
        "{\"type\":\"CNAME\",\"name\":\"$HOSTNAME_\",\"content\":\"$target\",\"proxied\":true,\"comment\":\"Instinct map tile origin (tunnel)\"}" | ok
elif [[ $existing == *",CNAME,$target" ]]; then
    echo "already there"
else
    echo "a different record exists: $existing - not touched" >&2
    exit 1
fi

echo "== tunnel routing $HOSTNAME_ -> $SERVICE"
api PUT "/accounts/$ACCOUNT/cfd_tunnel/$TUNNEL/configurations" \
    "{\"config\":{\"ingress\":[{\"hostname\":\"$HOSTNAME_\",\"service\":\"$SERVICE\"},{\"service\":\"http_status:404\"}]}}" | ok
unset TOKEN
