#!/usr/bin/env bash
# Read-only diagnosis of HCG Origin and HCG Server on this Mac. Changes nothing, stops nothing,
# prints no secrets (no tokens, invitation codes or private keys).
#
# It answers two questions explicitly:
#   Q1. Which process occupies Origin's configured listener port?
#   Q2. Is a copy of Origin starting its own (duplicate, obsolete) Connector gateway instead of using
#       HCG Server's existing service?
#
#   ./scripts/diagnose-gateway.sh            (or: bash diagnose-gateway.sh from anywhere)
#   ./scripts/diagnose-gateway.sh > origin-diagnosis.txt
set -uo pipefail
[[ "$(uname)" == "Darwin" ]] || { echo "Run this on the Mac where HCG Origin runs."; exit 1; }
DATA="${HCG_ORIGIN_DATA_DIR:-$HOME/Library/Application Support/HCG Origin}"
SERVER_DATA="${HCG_SERVER_DATA_DIR:-$HOME/Library/Application Support/HCG Server/agent}"
with_timeout() { local t="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
hr() { echo; echo "== $*"; }
CONCLUSIONS=()
conclude() { CONCLUSIONS+=("$*"); }
Q1=""; Q2=""
# Origin < 0.4.0 runs its own hcg-origin/2 gateway; 0.4.0 and later do not listen at all.
runs_own_gateway() { python3 -c 'import sys; v=[int(x) for x in (sys.argv[1].split(".")+["0","0"])[:3] if x.isdigit()] or [9]; sys.exit(0 if v < [0,4,0] else 1)' "$1" 2>/dev/null; }
describe_pid() { # pid → one line: what program this is
  local pid="$1" exe app ver
  exe=$(ps -o comm= -p "$pid" 2>/dev/null)
  case "$exe" in
    */HCGOrigin)
      app="${exe%/Contents/MacOS/HCGOrigin}"
      ver=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" 2>/dev/null || echo "?")
      if runs_own_gateway "$ver"; then echo "HCG Origin $ver (pid $pid, $app) — runs Origin's OWN Connector gateway (hcg-origin/2, retired in 0.4.0)"
      else echo "HCG Origin $ver (pid $pid, $app) — management interface, should not listen"; fi ;;
    *hcg-agent*|*HCG\ Server*|*HCGServer*) echo "HCG Server agent (pid $pid, $exe)" ;;
    "") echo "process $pid (no longer running)" ;;
    *) echo "another program: $exe (pid $pid)" ;;
  esac
}

echo "HCG Origin / HCG Server diagnosis — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)) · $(sysctl -n machdep.cpu.brand_string 2>/dev/null) · $(uname -m)"

hr "1. Running copies of HCG Origin"
PIDS=$(pgrep -x HCGOrigin || true)
OLD_COPIES=()
if [[ -z "$PIDS" ]]; then
  echo "none running"
else
  for pid in $PIDS; do
    exe=$(ps -o comm= -p "$pid" 2>/dev/null); app="${exe%/Contents/MacOS/HCGOrigin}"
    ver=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" 2>/dev/null || echo "?")
    build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist" 2>/dev/null || echo "?")
    commit=$(plutil -extract HCGSourceCommit raw "$app/Contents/Info.plist" 2>/dev/null || echo "?")
    echo "pid $pid · $app · version $ver ($build) · commit $commit · started $(ps -o lstart= -p "$pid")"
    runs_own_gateway "$ver" && OLD_COPIES+=("$ver at $app (pid $pid)")
  done
  n=$(echo "$PIDS" | wc -w | tr -d ' ')
  [[ "$n" -gt 1 ]] && conclude "$n copies of HCG Origin are running. Quit all but one (this script stops nothing)."
fi
echo "installed copies:"
mdfind 'kMDItemCFBundleIdentifier == "com.hakmicapitalgroup.hcgorigin*"' 2>/dev/null | while read -r a; do
  echo "  $(plutil -extract CFBundleShortVersionString raw "$a/Contents/Info.plist" 2>/dev/null || echo "?") · $a"
done

hr "2. Origin settings and kept records (non-secret)"
PORT=47700; LAN=false; MODE="?"; SERVER_URL=""
if [[ -f "$DATA/settings.json" ]]; then
  read -r PORT LAN MODE SERVER_URL < <(python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); print(s.get("listenPort",47700), str(s.get("allowLocalNetwork",False)).lower(), s.get("centralMode","?"), (s.get("hcgServer") or {}).get("adminURL","-"))' "$DATA/settings.json")
  echo "data folder: $DATA"
  echo "configured Connector port: $PORT · local network: $LAN · central mode: $MODE"
  echo "HCG Server connection in Origin: ${SERVER_URL/-/none}"
else
  echo "no settings.json in $DATA (defaults: port 47700, this Mac only)"
fi
if [[ -f "$DATA/state.json" ]]; then
  python3 - "$DATA/state.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
d, r = s.get("devices", []), s.get("requests", [])
active = sum(1 for x in d if x.get("status") == "active")
print(f"records from Origin's own gateway: {len(d)} device(s) ({active} active), {len(r)} request(s) - kept unchanged by 0.4.0")
PY
fi
for item in gateway-signing-key.p256 gateway-signing-key.secure-enclave hcg-server-admin-token; do
  security find-generic-password -s "HCG Origin" -a "$item" >/dev/null 2>&1 && echo "Keychain item HCG Origin/$item: present (value not read)"
done
if [[ -f "$DATA/gateway.lock" ]]; then
  lp=$(tr -d '\n' < "$DATA/gateway.lock" 2>/dev/null)
  if [[ -n "$lp" ]] && kill -0 "$lp" 2>/dev/null; then echo "data-folder lock: held by $(describe_pid "$lp")"
  else echo "data-folder lock: free (last holder $lp is not running)"; fi
fi

hr "3. Q1 — who listens on port $PORT"
OWN=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null)
if [[ -z "$OWN" ]]; then
  echo "nothing listens on TCP $PORT"
  Q1="Nothing occupies port $PORT right now."
else
  echo "$OWN"
  owners=""
  for op in $(echo "$OWN" | awk 'NR>1{print $2}' | sort -u); do
    d=$(describe_pid "$op"); echo "→ $d"; owners+="${owners:+; }$d"
  done
  Q1="Port $PORT is held by: $owners."
  echo "$OWN" | awk 'NR>1{print $9}' | grep -qv '^127\.0\.0\.1:' && conclude "Something listens on port $PORT beyond 127.0.0.1 — check it before anything else."
  if echo "$owners" | grep -q "another program"; then
    conclude "Port $PORT belongs to an unrelated program. Origin 0.4.0 no longer needs this port, so leave that program alone."
  fi
fi
ALL_ORIGIN_LISTEN=""
for pid in $PIDS; do
  l=$(lsof -nP -a -p "$pid" -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1{print $9}' | paste -sd' ' -)
  [[ -n "$l" ]] && ALL_ORIGIN_LISTEN+="pid $pid listens on $l; "
done
[[ -n "$ALL_ORIGIN_LISTEN" ]] && echo "HCG Origin listening sockets: $ALL_ORIGIN_LISTEN"

hr "4. HCG Server on this Mac (enrollment and communication)"
SERVER_PIDS=$(pgrep -f 'hcg-agent run|HCG Server.app/Contents/MacOS' || true)
if [[ -f "$SERVER_DATA/runtime.json" ]]; then
  read -r ADMIN PEER RPID < <(python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r.get("adminAddress","-"), r.get("peerAddress","-"), r.get("pid","-"))' "$SERVER_DATA/runtime.json")
  echo "runtime.json: owner API $ADMIN · peer API $PEER · pid $RPID"
  if [[ "$RPID" != "-" ]] && kill -0 "$RPID" 2>/dev/null; then echo "HCG Server agent is running (pid $RPID)"; else echo "runtime.json is stale (pid $RPID not running)"; fi
  H=$(with_timeout 5 curl -sf "http://$ADMIN/healthz" 2>/dev/null)
  [[ -n "$H" ]] && echo "health: $H" || echo "owner API $ADMIN does not answer"
  [[ "$RPID" != "-" ]] && lsof -nP -a -p "$RPID" -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1{print "  listens: "$9}'
  if [[ -n "$SERVER_URL" && "$SERVER_URL" != "-" && "$SERVER_URL" != "http://$ADMIN" ]]; then
    conclude "Origin is configured for HCG Server at $SERVER_URL but HCG Server now runs at http://$ADMIN — reconnect in Origin's Settings."
  fi
else
  echo "no HCG Server runtime file in $SERVER_DATA"
fi
[[ -n "$SERVER_PIDS" ]] && for p in $SERVER_PIDS; do echo "process: $(describe_pid "$p")"; done
[[ -z "$SERVER_PIDS" && ! -f "$SERVER_DATA/runtime.json" ]] && conclude "HCG Server is not running on this Mac. Devices enroll through HCG Server: start it, then connect Origin to it (Settings → HCG Server)."

hr "5. Q2 — duplicate gateway?"
if [[ ${#OLD_COPIES[@]} -gt 0 ]]; then
  Q2="YES: HCG Origin ${OLD_COPIES[*]} starts Origin's own hcg-origin/2 Connector gateway on port $PORT. That duplicates HCG Server's pairing role and is obsolete. Install Origin 0.4.0 or later: it retires that gateway, keeps its records/key/settings unchanged, and manages devices through HCG Server."
elif [[ -n "$PIDS" && -n "$ALL_ORIGIN_LISTEN" ]]; then
  Q2="UNEXPECTED: an Origin 0.4+ copy is listening ($ALL_ORIGIN_LISTEN). Release builds must not; report this with the output above."
elif [[ -n "$PIDS" ]]; then
  Q2="NO: the running Origin is 0.4.0 or later and listens on nothing; devices enroll through HCG Server."
else
  Q2="Origin is not running, so it starts no gateway now. Versions before 0.4.0 would start one on port $PORT when opened."
fi
echo "$Q2"

hr "6. Encrypted transport on 127.0.0.1:$PORT (only if something listens)"
if [[ -n "$OWN" ]]; then
  HS=$(echo | with_timeout 10 openssl s_client -connect "127.0.0.1:$PORT" -tls1_3 2>&1)
  if echo "$HS" | grep -q "BEGIN CERTIFICATE"; then
    FP=$(echo "$HS" | openssl x509 -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform DER 2>/dev/null | shasum -a 256 | cut -d' ' -f1)
    echo "TLS 1.3 handshake OK · served key fingerprint $FP"
    echo "$HS" | grep -E "subject=" | head -1
  else
    echo "no TLS 1.3 answer: $(echo "$HS" | tail -1)"
  fi
else
  echo "skipped"
fi

hr "7. Origin's own record (last 15 gateway/error entries)"
if [[ -f "$DATA/activity.jsonl" ]]; then
  python3 - "$DATA/activity.jsonl" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
rows = [r for r in rows if r.get("kind") in ("gateway", "error", "security")][-15:]
for r in rows: print(f'{r["at"]}  {r["severity"]:7}  {r["title"]} — {r["detail"][:220]}')
PY
else
  echo "no activity log"
fi

hr "8. Unified log (HCG Origin subsystem, last 2 h)"
log show --last 2h --info --style compact --predicate 'subsystem == "com.hakmicapitalgroup.hcgorigin"' 2>/dev/null \
  | grep -Ei "listener|gateway|tls|error|lock|keychain|hcg server" | tail -25 || echo "(no entries)"

hr "9. Production configuration of the running copy (public values only)"
for pid in $PIDS; do
  exe=$(ps -o comm= -p "$pid" 2>/dev/null); app="${exe%/Contents/MacOS/HCGOrigin}"
  for k in HCGConnectIssuer HCGConnectClientID HCGConnectRedirectURI HCGEcosystemAPIBase; do
    v=$(plutil -extract "$k" raw "$app/Contents/Info.plist" 2>/dev/null)
    printf '%-24s %s\n' "$k" "${v:-<empty — not issued>}"
  done
done

hr "Answers"
echo "Q1. $Q1"
echo "Q2. $Q2"
if [[ ${#CONCLUSIONS[@]} -gt 0 ]]; then
  echo
  for c in "${CONCLUSIONS[@]}"; do echo "• $c"; done
fi
echo
echo "This script stopped nothing and changed nothing."
