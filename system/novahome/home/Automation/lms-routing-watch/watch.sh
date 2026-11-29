#!/usr/bin/env bash
# One run: is every LMS path on learning.eecglobal.com still served by the LMS? Detail: NOTES.md.
# Prints one line per problem and exits 1 if there is any; run.sh turns that into Gotify alerts.
set -uo pipefail
CLONE="$HOME/.cache/lms-routing-watch/lms-seo"
SEO_APP=dpc74dxg3gnydpjs4n34jly1
problems=()

# lms-seo main as deployed: its path list and scripts.
if [ -d "$CLONE/.git" ]; then
  git -C "$CLONE" fetch -q --depth 1 origin main && git -C "$CLONE" reset -q --hard FETCH_HEAD
else
  mkdir -p "$(dirname "$CLONE")" && gh repo clone eecglobaldev/lms-seo "$CLONE" -- -q --depth 1
fi || problems+=("cannot update the lms-seo clone")

# 1. Live: every LMS path and probe answered by the LMS.
if ! out=$(node "$CLONE/scripts/ops/check-lms-routing.mjs" 2>&1); then
  problems+=("live check failed:"$'\n'"$(printf '%s\n' "$out" | grep -v '^ok')")
fi

# 2. The LMS's own list equals lms-seo's list.
lms=$(gh api -H "Accept: application/vnd.github.raw" repos/eecglobaldev/EEC-Learning/contents/lib/routing/rootPaths.json 2>/dev/null |
  node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.parse(s).sort().join(" ")))') ||
  problems+=("cannot read EEC-Learning lib/routing/rootPaths.json on main")
seo=$(node -e 'console.log(require(process.argv[1]).paths.sort().join(" "))' "$CLONE/src/data/routing/lms-paths.json")
[ -z "$lms" ] || [ "$lms" = "$seo" ] || problems+=("path lists differ"$'\n'"LMS:     $lms"$'\n'"lms-seo: $seo")

# 3. The Coolify labels carry exactly the generated rule (catches hand edits).
want=$(node "$CLONE/scripts/ops/traefik-rule.mjs")
labels=$("$HOME/.novacode/skills/coolify/coolify.sh" GET "/applications/$SEO_APP" |
  python3 -c 'import sys,json,base64
l=json.load(sys.stdin)["custom_labels"] or ""
try: l=base64.b64decode(l).decode()
except Exception: pass
print(l)') || problems+=("cannot read the lms-seo Coolify labels")
for r in http https; do
  got=$(printf '%s\n' "$labels" | sed -n "s/^traefik.http.routers.lms-seo-main-$r.rule=//p")
  [ "$got" = "$want" ] || problems+=("router lms-seo-main-$r rule differs from npm run traefik-rule")
done

[ ${#problems[@]} -eq 0 ] && exit 0
printf '%s\n' "${problems[@]}"
exit 1
