#!/usr/bin/env bash
# Create (or adopt) the "novahome" Cloudflare Tunnel and point HOSTNAME at it.
# Idempotent: re-running reuses an existing tunnel of the same name and updates DNS in place.
#
# Requires CLOUDFLARE_API in ~/.env with these token permissions:
#   Account -> Cloudflare Tunnel : Edit
#   Zone    -> DNS               : Edit   (on novarch.site)
set -euo pipefail

export TUNNEL_NAME="${TUNNEL_NAME:-novahome}"
export TUNNEL_HOSTNAME="${TUNNEL_HOSTNAME:-watch.novarch.site}"
ZONE_NAME="${ZONE_NAME:-novarch.site}"

cd "$(dirname "$0")"
set -a; . "$HOME/.env"; set +a
: "${CLOUDFLARE_API:?CLOUDFLARE_API not set in ~/.env}"

api() {
  local method=$1 path=$2
  shift 2
  curl -sS -m 30 -X "$method" \
    -H "Authorization: Bearer $CLOUDFLARE_API" \
    -H "Content-Type: application/json" \
    "https://api.cloudflare.com/client/v4$path" "$@"
}

# jq is not installed on this host; python3 always is.
jget() { python3 -c "import sys,json;d=json.load(sys.stdin);print($1)"; }

die_unless_ok() {
  python3 - "$1" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
if not d.get("success"):
    sys.exit("Cloudflare API error: %s" % json.dumps(d.get("errors")))
PY
}

echo "==> resolving zone $ZONE_NAME"
ZONE_JSON=$(api GET "/zones?name=$ZONE_NAME")
die_unless_ok "$ZONE_JSON"
ZONE_ID=$(printf '%s' "$ZONE_JSON" | jget 'd["result"][0]["id"]')
ACCOUNT_ID=$(printf '%s' "$ZONE_JSON" | jget 'd["result"][0]["account"]["id"]')
echo "    zone=$ZONE_ID account=$ACCOUNT_ID"

echo "==> looking for existing tunnel '$TUNNEL_NAME'"
LIST=$(api GET "/accounts/$ACCOUNT_ID/cfd_tunnel?is_deleted=false&name=$TUNNEL_NAME")
die_unless_ok "$LIST"
TUNNEL_ID=$(printf '%s' "$LIST" | jget '(d["result"] or [{}])[0].get("id","")')

if [ -n "$TUNNEL_ID" ]; then
  echo "    reusing $TUNNEL_ID"
  if [ ! -s credentials.json ]; then
    echo "!!! Tunnel exists but credentials.json is missing. The tunnel secret is only" >&2
    echo "!!! returned at creation time, so delete the tunnel in the dashboard and re-run:" >&2
    echo "!!!   https://one.dash.cloudflare.com -> Networks -> Tunnels" >&2
    exit 1
  fi
else
  echo "==> creating tunnel"
  export SECRET
  SECRET=$(openssl rand -base64 32)
  BODY=$(python3 -c "import json,os;print(json.dumps({'name':os.environ['TUNNEL_NAME'],'tunnel_secret':os.environ['SECRET'],'config_src':'local'}))")
  CREATED=$(api POST "/accounts/$ACCOUNT_ID/cfd_tunnel" --data "$BODY")
  die_unless_ok "$CREATED"
  TUNNEL_ID=$(printf '%s' "$CREATED" | jget 'd["result"]["id"]')
  ACCOUNT_ID="$ACCOUNT_ID" TUNNEL_ID="$TUNNEL_ID" python3 -c "
import json, os
json.dump({'AccountTag': os.environ['ACCOUNT_ID'],
           'TunnelSecret': os.environ['SECRET'],
           'TunnelID': os.environ['TUNNEL_ID']},
          open('credentials.json', 'w'))
"
  chmod 600 credentials.json
  echo "    created $TUNNEL_ID, credentials.json written"
fi

echo "==> writing tunnel id into config.yml"
python3 - "$TUNNEL_ID" <<'PY'
import re, sys
tid = sys.argv[1]
p = "config.yml"
s = open(p).read()
s = re.sub(r"^tunnel: .*$", "tunnel: " + tid, s, count=1, flags=re.M)
open(p, "w").write(s)
PY

echo "==> pointing $TUNNEL_HOSTNAME at the tunnel"
export TARGET="$TUNNEL_ID.cfargotunnel.com"
EXISTING=$(api GET "/zones/$ZONE_ID/dns_records?name=$TUNNEL_HOSTNAME")
die_unless_ok "$EXISTING"
REC_ID=$(printf '%s' "$EXISTING" | jget '(d["result"] or [{}])[0].get("id","")')
# Must be proxied: a cfargotunnel.com target only resolves through Cloudflare's edge.
DNS_BODY=$(python3 -c "import json,os;print(json.dumps({'type':'CNAME','name':os.environ['TUNNEL_HOSTNAME'],'content':os.environ['TARGET'],'proxied':True,'ttl':1}))")
if [ -n "$REC_ID" ]; then
  OUT=$(api PUT "/zones/$ZONE_ID/dns_records/$REC_ID" --data "$DNS_BODY")
else
  OUT=$(api POST "/zones/$ZONE_ID/dns_records" --data "$DNS_BODY")
fi
die_unless_ok "$OUT"
echo "    $TUNNEL_HOSTNAME -> $TARGET (proxied)"

echo
echo "Done. Start it with:  docker compose up -d"
echo "Then check:           curl -s http://127.0.0.1:20241/ready"
