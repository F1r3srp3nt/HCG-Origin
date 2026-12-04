#!/usr/bin/env bash
# End-to-end verification of HCG Origin on a Mac. The same script runs on GitHub Actions
# (macos-latest) and on your own Mac; results are kept apart by environment.
#
#   ./scripts/verify-on-mac.sh                       build, test and run the full scenario
#   ./scripts/verify-on-mac.sh --skip-build          reuse build/ from a previous run
#   ./scripts/verify-on-mac.sh --expect-macos 27.0.1 --expect-chip "M4 Max"
#                                                    also record whether this is the expected machine
#   ./scripts/verify-on-mac.sh --save-evidence       copy the report and screenshots into docs/verification/
#   ./scripts/verify-on-mac.sh --hcg-server ~/src/HCG-Server
#                                                    also enroll a real SECOND COMPUTER (an HCG Server agent package
#                                                    built from that checkout, own data folder and key) and a Device
#                                                    Link test app through the real Origin app (needs Go 1.25+ and
#                                                    HCG Server main)
#
# Origin 0.4.0: Origin is the management interface; HCG Server / Device Link does enrollment. Checks:
#   swift test · release + UI-automation builds of one commit · the RELEASE app starts through
#   LaunchServices with its Connector gateway RETIRED (nothing listens, no gateway key created) ·
#   LEGACY regression (UI-automation build, gateway enabled explicitly with HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1,
#   LOCAL DEVELOPMENT SERVICE, not HCG): TLS 1.3 pinning, pairing, approval, rejection, expiry, duplicate,
#   outage, reconnect, revocation · the same data folder reopened by 0.4 in retired mode: records, gateway key
#   and settings preserved, nothing listens · optional HCG Server second-device enrollment · no secrets in
#   logs · your normal data and Keychain items unchanged.
#
# Isolation: temporary data folders, separate Keychain names and TLS certificate labels (all removed
# afterwards and checked), separate ports (47711, 47712, 47811 — not Origin's 47700 or the development
# service's 47800), a temporary test-client profile. The script refuses to run while your normal
# HCG Origin is open, and it stops only the copies it started.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SKIP_BUILD=0; SAVE=0; EXPECT_OS=""; EXPECT_CHIP=""; ALLOW_RUNNING=0; HCG_SERVER_SRC=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build) SKIP_BUILD=1 ;;
    --save-evidence) SAVE=1 ;;
    --expect-macos) EXPECT_OS="$2"; shift ;;
    --expect-chip) EXPECT_CHIP="$2"; shift ;;
    --allow-running-origin) ALLOW_RUNNING=1 ;;
    --hcg-server) HCG_SERVER_SRC="$2"; shift ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
  shift
done
[[ "$(uname)" == "Darwin" ]] || { echo "verify-on-mac.sh must run on macOS"; exit 1; }

# ---------- environment (kept separate: CI vs your own Mac) ----------
OS_VER="$(sw_vers -productVersion)"; OS_BUILD="$(sw_vers -buildVersion)"
CHIP="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)"
MODEL="$(sysctl -n hw.model 2>/dev/null || echo unknown)"
MEM_GB=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then CLASS="ci"; else CLASS="personal"; fi
SLUG="$(echo "$CHIP" | tr 'A-Z' 'a-z' | sed -E 's/[^a-z0-9]+/-/g; s/^-|-$//g')"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LABEL="$CLASS-macos-$OS_VER-$SLUG${GITHUB_RUN_ID:+-run$GITHUB_RUN_ID}-$STAMP"
V="$ROOT/build/verification/$LABEL"
mkdir -p "$V/screenshots" "$V/logs"
ln -sfn "$LABEL" "$ROOT/build/verification/latest"
REPORT="$V/report.md"
with_timeout() { local t="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
diagnose() {
  set +e
  local d="$V/logs/diagnostics"; mkdir -p "$d"
  cp "$DATA/activity.jsonl" "$d/origin-activity.jsonl" 2>/dev/null
  cp "$RDATA/activity.jsonl" "$d/release-activity.jsonl" 2>/dev/null
  log show --last 5m --style compact --predicate 'process == "HCGOrigin" OR subsystem == "com.hakmicapitalgroup.hcgorigin"' > "$d/unified-log-hcgorigin.txt" 2>&1
  log show --last 5m --style compact --predicate 'process == "securityd" OR process == "SecurityAgent"' 2>/dev/null | tail -300 > "$d/unified-log-security.txt"
  lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | grep -E "4771|4781|COMMAND" > "$d/listening.txt"
  (echo | with_timeout 10 openssl s_client -connect "127.0.0.1:$GW_PORT" -tls1_3 -brief) > "$d/openssl-probe.txt" 2>&1
  set -e
}
fail() { echo "FAIL: $*" >&2; echo "- FAIL: $*" >> "$REPORT"; diagnose 2>/dev/null || true; exit 1; }
step() { echo; echo "== $*"; echo "" >> "$REPORT"; echo "### $*" >> "$REPORT"; }
ok() { echo "   ok: $*"; echo "- PASS: $*" >> "$REPORT"; }
note() { echo "   note: $*"; echo "- NOTE: $*" >> "$REPORT"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/hcg-origin-verify.XXXXXX")"
DATA="$WORK/data"; AUTO="$WORK/automation"; CLIENTS="$WORK/clients"; RDATA="$WORK/release-data"
mkdir -p "$DATA" "$AUTO" "$CLIENTS" "$RDATA"
DEV_PORT=47811; GW_PORT=47711; RELEASE_PORT=47712
RUN_TAG="hcg-origin-verify-$STAMP-$$"
KC_SERVICE="HCG Origin verification $STAMP app"
KC_RELEASE="HCG Origin verification $STAMP release"
KC_SERVICES=("$KC_SERVICE" "$KC_RELEASE")
APP_PID=""; DEV_PID=""; CLEANED=0

cleanup() {
  [[ $CLEANED == 1 ]] && return 0
  CLEANED=1
  [[ -n "$APP_PID" ]] && kill "$APP_PID" 2>/dev/null || true
  [[ -n "$DEV_PID" ]] && kill "$DEV_PID" 2>/dev/null || true
  [[ -n "${BLOCKER_PID:-}" ]] && kill "$BLOCKER_PID" 2>/dev/null || true
  [[ -n "${HCGDEV_PID:-}" ]] && kill "$HCGDEV_PID" 2>/dev/null || true
  [[ -n "${HCGS_PID:-}" ]] && kill "$HCGS_PID" 2>/dev/null || true
  [[ -n "${SECOND_PID:-}" ]] && kill "$SECOND_PID" 2>/dev/null || true
  pkill -f -- "--verification-run $RUN_TAG" 2>/dev/null || true
  sleep 1
  for svc in "${KC_SERVICES[@]}"; do
    for item in gateway-signing-key.p256 gateway-signing-key.secure-enclave session-token.development session-token.production hcg-server-admin-token; do
      security delete-generic-password -s "$svc" -a "$item" >/dev/null 2>&1 || true
    done
    for _ in 1 2 3; do security delete-identity -c "HCG Origin TLS ($svc)" >/dev/null 2>&1 || break; done
    for _ in 1 2 3; do security delete-certificate -c "HCG Origin TLS ($svc)" >/dev/null 2>&1 || break; done
  done
  rm -rf "$WORK"
}
trap cleanup EXIT

NORMAL_DATA="$HOME/Library/Application Support/HCG Origin"
NORMAL_TC="$HOME/Library/Application Support/HCG Connector Test Client"
NORMAL_DEV="$HOME/Library/Application Support/HCG Origin Development Service"
# Fingerprint of everything the script must not change. Hashes and attributes only — never secret values.
preservation_snapshot() {
  for d in "$NORMAL_DATA" "$NORMAL_TC" "$NORMAL_DEV"; do
    if [[ -d "$d" ]]; then
      (cd "$d" && find . -type f -print0 | sort -z | xargs -0 shasum -a 256 2>/dev/null) | sed "s|^|$(basename "$d"): |"
    else
      echo "$(basename "$d"): absent"
    fi
  done
  for item in gateway-signing-key.p256 gateway-signing-key.secure-enclave session-token.development session-token.production hcg-server-admin-token; do
    if out=$(security find-generic-password -s "HCG Origin" -a "$item" 2>/dev/null); then
      echo "keychain HCG Origin/$item: present $(echo "$out" | grep -E '"(mdat|cdat)"' | shasum -a 256 | cut -c1-16)"
    else
      echo "keychain HCG Origin/$item: absent"
    fi
  done
  if out=$(security find-certificate -a -c "HCG Origin TLS (HCG Origin)" -Z 2>/dev/null) && [[ -n "$out" ]]; then
    echo "keychain TLS certificate HCG Origin TLS (HCG Origin): $(echo "$out" | grep -E 'SHA-256 hash' | tr -d ' ' | shasum -a 256 | cut -c1-16)"
  else
    echo "keychain TLS certificate HCG Origin TLS (HCG Origin): absent"
  fi
}
leftovers() {
  security find-certificate -a -c "HCG Origin TLS (HCG Origin verification" 2>/dev/null | grep -c '"labl"' || true
  security find-certificate -a -c "HCG Origin TEST" 2>/dev/null | grep -c '"labl"' || true
}

{
  echo "# HCG Origin — Mac verification report"
  echo
  if [[ $CLASS == ci ]]; then
    echo "**Environment: GitHub Actions hosted runner (CI) — NOT your Mac.**"
  else
    echo "**Environment: personal Mac (not CI).** Results here are separate from the CI results."
  fi
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| macOS | $OS_VER ($OS_BUILD) |"
  echo "| Chip / model / memory | $CHIP / $MODEL / ${MEM_GB} GB |"
  echo "| Architecture | $(uname -m) |"
  echo "| Commit | $(git rev-parse --short=12 HEAD)$( [[ -n "$(git status --porcelain --untracked-files=no)" ]] && echo ' (dirty)') |"
  echo "| Date (UTC) | $(date -u +%Y-%m-%dT%H:%M:%SZ) |"
  echo "| CI run | ${GITHUB_RUN_ID:-—} |"
  echo
  echo "**Central service in every enrollment below: the LOCAL DEVELOPMENT SERVICE (not HCG, not ERP).**"
  echo "Production HCG verification was not exercised: no HCG Connect client or central API has been issued."
} > "$REPORT"
python3 - "$V/environment.json" "$CLASS" "$OS_VER" "$OS_BUILD" "$CHIP" "$MODEL" "$(uname -m)" "$(git rev-parse HEAD)" "${GITHUB_RUN_ID:-}" <<'PY'
import json, sys
k = ["class", "macos", "macos_build", "chip", "model", "arch", "commit", "ci_run"]
json.dump(dict(zip(k, sys.argv[2:])), open(sys.argv[1], "w"), indent=2)
PY

step "Environment"
if [[ -n "$EXPECT_OS" ]]; then
  [[ "$OS_VER" == "$EXPECT_OS" ]] && ok "macOS $OS_VER as expected" || note "expected macOS $EXPECT_OS but this Mac runs $OS_VER ($OS_BUILD)"
fi
if [[ -n "$EXPECT_CHIP" ]]; then
  [[ "$CHIP" == *"$EXPECT_CHIP"* ]] && ok "chip $CHIP as expected" || note "expected chip $EXPECT_CHIP but this Mac reports $CHIP"
fi
ok "results folder: build/verification/$LABEL"

step "Your normal HCG Origin data and Keychain (before)"
if pgrep -x HCGOrigin >/dev/null 2>&1; then
  if [[ $ALLOW_RUNNING == 1 ]]; then
    note "a normal HCG Origin is running; the before/after data comparison is skipped because it may change on its own"
  else
    fail "HCG Origin is running. Quit it first (its data would change during the run), or pass --allow-running-origin."
  fi
fi
preservation_snapshot > "$V/logs/preservation-before.txt"
ok "recorded fingerprints of $(wc -l < "$V/logs/preservation-before.txt" | tr -d ' ') normal items (hashes only, no secret values)"

step "Swift tests"
swift test 2>&1 | tee "$V/logs/swift-test.log" | grep -E "Executed|error|failed" | tail -5
grep -q "with 0 failures" "$V/logs/swift-test.log" || fail "swift test failed (see logs/swift-test.log)"
ok "$(grep -E 'Executed [0-9]+ tests' "$V/logs/swift-test.log" | tail -1 | sed 's/^[[:space:]]*//')"
grep -q "TLSTransportTests" "$V/logs/swift-test.log" && ok "TLS transport tests ran (pinned TLS 1.3 end to end, wrong pin refused, cleartext refused, unpinned trust refused)"

if [[ $SKIP_BUILD == 0 ]]; then
  step "Build"
  ./scripts/build-macos-app.sh 2>&1 | tee "$V/logs/build-release.log" | tail -4
  HCG_ORIGIN_VARIANT=automation ./scripts/build-macos-app.sh 2>&1 | tee "$V/logs/build-automation.log" | tail -2
fi
RELEASE_APP="$ROOT/build/release/HCG Origin.app"
AUTO_APP="$ROOT/build/automation/HCG Origin.app"
TOOLS="$ROOT/build/tools"
[[ -d "$RELEASE_APP" && -d "$AUTO_APP" ]] || fail "apps not built"
cp "$ROOT/build/release/BUILD-INFO.txt" "$V/"
ok "release app: $(plutil -extract CFBundleShortVersionString raw "$RELEASE_APP/Contents/Info.plist") ($(plutil -extract CFBundleVersion raw "$RELEASE_APP/Contents/Info.plist")) commit $(plutil -extract HCGSourceCommit raw "$RELEASE_APP/Contents/Info.plist"), $(lipo -archs "$RELEASE_APP/Contents/MacOS/HCGOrigin")"
codesign --verify --strict "$RELEASE_APP" && ok "release app signature verifies (ad hoc)"

step "Release app launches through LaunchServices"
printf '{"listenPort": %s, "gatewayName": "Release launch check", "allowLocalNetwork": false, "centralMode": "production", "developmentServiceURL": "http://127.0.0.1:%s/api/public/origin/v1", "invitationTTLSeconds": 300, "keepRunningInBackground": false, "heartbeatIntervalSeconds": 10, "disconnectAfterSeconds": 35, "centralSyncSeconds": 4, "requestTTLSeconds": 1800}\n' "$RELEASE_PORT" "$DEV_PORT" > "$RDATA/settings.json"
# Own Keychain name: items one ad-hoc build creates trigger an access prompt in another build.
# HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1 is passed on purpose: release builds must ignore it (only UI-automation builds honour it).
open -n "$RELEASE_APP" --env HCG_ORIGIN_DATA_DIR="$RDATA" --env HCG_ORIGIN_KEYCHAIN_SERVICE="$KC_RELEASE" --env HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1 --args --verification-run "$RUN_TAG"
for i in $(seq 1 30); do pgrep -f -- "--verification-run $RUN_TAG" >/dev/null && break; sleep 0.5; done
pgrep -f -- "--verification-run $RUN_TAG" >/dev/null || fail "release app did not start"
for i in $(seq 1 30); do grep -q "Origin started (management interface)" "$RDATA/activity.jsonl" 2>/dev/null && break; sleep 0.5; done
pgrep -f -- "--verification-run $RUN_TAG" >/dev/null || fail "release app exited after launch"
screencapture -x "$V/screenshots/00-release-launch-fullscreen.png" 2>/dev/null || true
grep -q "Origin started (management interface)" "$RDATA/activity.jsonl" && ok "release app started through LaunchServices as the management interface" \
  || fail "release app did not start as the management interface: $(tail -3 "$RDATA/activity.jsonl")"
RPID="$(pgrep -f -- "--verification-run $RUN_TAG" | head -1)"
if lsof -nP -a -p "$RPID" -iTCP -sTCP:LISTEN 2>/dev/null | grep -q LISTEN; then
  fail "the release app listens on a TCP port: $(lsof -nP -a -p "$RPID" -iTCP -sTCP:LISTEN | tail -n +2)"
fi
ok "the release app opens no listening port, even with HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1 set (its Connector gateway is retired; port $RELEASE_PORT stays free)"
grep -q "LEGACY Connector gateway" "$RDATA/activity.jsonl" && fail "the release app started the legacy gateway"
for item in gateway-signing-key.p256 gateway-signing-key.secure-enclave; do
  security find-generic-password -s "$KC_RELEASE" -a "$item" >/dev/null 2>&1 && fail "the release app created a gateway key ($item)"
done
ok "the release app created no gateway key"
pkill -f -- "--verification-run $RUN_TAG" || true
sleep 1

step "Local development service (NOT HCG)"
"$TOOLS/hcg-central-devservice" --port "$DEV_PORT" --state "$WORK/devservice/state.json" --admin-token-file "$WORK/devservice/admin-token" \
  > "$V/logs/devservice.log" 2>&1 &
DEV_PID=$!
for i in $(seq 1 40); do curl -sf "http://127.0.0.1:$DEV_PORT/api/public/origin/v1/health" >/dev/null && break; sleep 0.25; done
curl -sf "http://127.0.0.1:$DEV_PORT/api/public/origin/v1/health" >/dev/null || fail "development service did not start"
ADMIN="$(cat "$WORK/devservice/admin-token")"
admin() { curl -sf -X "$1" -H "X-HCG-Dev-Admin: $ADMIN" -H "Content-Type: application/json" ${3:+-d "$3"} "http://127.0.0.1:$DEV_PORT/dev/v1/admin/$2"; }
ok "development service on 127.0.0.1:$DEV_PORT"

step "LEGACY regression: UI-automation build with the retired Connector gateway enabled explicitly"
note "the scenario below exercises Origin's former hcg-origin/2 gateway only to prove its records survive the upgrade; it is not how devices enroll in 0.4"
printf '{"listenPort": %s, "gatewayName": "MacBook Pro (verification)", "allowLocalNetwork": false, "centralMode": "production", "developmentServiceURL": "http://127.0.0.1:%s/api/public/origin/v1", "invitationTTLSeconds": 300, "keepRunningInBackground": false, "heartbeatIntervalSeconds": 10, "disconnectAfterSeconds": 20, "centralSyncSeconds": 2, "requestTTLSeconds": 1800}\n' "$GW_PORT" "$DEV_PORT" > "$DATA/settings.json"
# Port conflict: a placeholder listener started by THIS script occupies the gateway port first.
python3 -c 'import socket,time,sys; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 0); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(1); time.sleep(600)' "$GW_PORT" &
BLOCKER_PID=$!
sleep 1
HCG_ORIGIN_DATA_DIR="$DATA" HCG_ORIGIN_AUTOMATION_DIR="$AUTO" HCG_ORIGIN_KEYCHAIN_SERVICE="$KC_SERVICE" HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1 \
  "$AUTO_APP/Contents/MacOS/HCGOrigin" > "$V/logs/app.log" 2>&1 &
APP_PID=$!
for i in $(seq 1 60); do [[ -f "$AUTO/ready.json" ]] && break; sleep 0.5; done
[[ -f "$AUTO/ready.json" ]] || fail "automation build did not become ready"
ok "app running (pid $APP_PID): $(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["build"])' "$AUTO/ready.json")"

N=0
cmd() { # cmd <action> [arg] → prints result JSON path; fails on ok=false unless ALLOW_FAIL=1
  N=$((N + 1)); local id; id=$(printf '%04d' $N)
  python3 -c 'import json,sys; print(json.dumps({"id":sys.argv[1],"action":sys.argv[2],"arg":(sys.argv[3] if len(sys.argv)>3 else None)}))' "$id" "$@" > "$AUTO/commands/$id.json.tmp"
  mv "$AUTO/commands/$id.json.tmp" "$AUTO/commands/$id.json"
  for i in $(seq 1 120); do [[ -f "$AUTO/results/$id.json" ]] && break; sleep 0.25; done
  [[ -f "$AUTO/results/$id.json" ]] || fail "no result for $*"
  cp "$AUTO/results/$id.json" "$AUTO/last.json"
  if [[ "${ALLOW_FAIL:-0}" != 1 ]] && [[ "$(field ok)" != "true" ]]; then fail "$* → $(field error)"; fi
}
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2],""))' "$AUTO/last.json" "$1"; }
shot() {
  cmd screenshot "$1"
  local wn rect; wn=$(field windowNumber); rect=$(field windowRect)
  # The screen rectangle includes attached sheets (the pairing invitation); the window ID does not.
  if [[ -n "$rect" ]]; then screencapture -x -R "$rect" "$V/screenshots/$1.png" 2>/dev/null || true
  elif [[ "$wn" != "-1" && -n "$wn" ]]; then screencapture -x -o -l "$wn" "$V/screenshots/$1.png" 2>/dev/null || true; fi
  [[ -s "$V/screenshots/$1.png" ]] || cp "$AUTO/screenshots/$1-window.png" "$V/screenshots/$1.png" 2>/dev/null || true
}
wait_for() { # wait_for <field> <python-substring> <description>
  for i in $(seq 1 80); do cmd state; [[ "$(field "$1")" == *"$2"* ]] && return 0; sleep 0.5; done
  fail "timed out waiting for $3 ($1=$(field "$1"))"
}
client() { "$TOOLS/hcg-connector-testclient" "$@"; }
export HCG_CONNECTOR_TESTCLIENT_DIR="$CLIENTS"

step "Gateway port conflict: identified and recovered"
wait_for listenerFailure "port_in_use" "port conflict reported"
FAILTXT="$(field listenerFailure)"
echo "$FAILTXT" | grep -q "process $BLOCKER_PID" && ok "Origin reports the port conflict and names the owner: ${FAILTXT#port_in_use: }" \
  || ok "Origin reports the port conflict: ${FAILTXT#port_in_use: } (owner lookup did not name process $BLOCKER_PID)"
cmd select overview
shot 00b-port-conflict
kill "$BLOCKER_PID" 2>/dev/null || true; wait "$BLOCKER_PID" 2>/dev/null || true
echo "   waiting for the automatic retry (≤ 20 s)…"
wait_for listener "listening" "listener recovered without restart"
ok "the listener recovered automatically once the port was free (no restart, nothing else stopped)"
wait_for selfTest "passed" "gateway self-test"
ok "gateway self-test passed: a real pinned TLS 1.3 request to 127.0.0.1:$GW_PORT returned a correctly signed answer"

step "Production HCG is unavailable (nothing issued)"
cmd select overview
[[ "$(field pairing)" == unavailable* ]] || fail "production pairing should be unavailable"
ok "pairing unavailable in production: $(field pairing | cut -c1-140)…"
shot 01-overview-production-unconfigured
cmd select settings
shot 02-settings-production-unavailable

step "Development sign-in and gateway registration (LOCAL DEVELOPMENT SERVICE)"
cmd setMode development
cmd devSignIn "owner@dev.local"
cmd sync
wait_for pairing available "pairing available"
[[ "$(field gatewayId)" == hcgdev_gw_* ]] || fail "gateway ID not issued by the development service"
ok "signed in to the development service; gateway ID issued centrally: $(field gatewayId)"
cmd select overview
shot 03-overview-development-ready

step "Encrypted transport (hcg-origin/2)"
[[ "$(field transport)" == "tls13-pinned" ]] || fail "Origin is not offering tls13-pinned (transport=$(field transport))"
TLSFP="$(field tlsFingerprint)"
[[ ${#TLSFP} == 64 ]] || fail "no TLS fingerprint"
HS="$(echo | with_timeout 15 openssl s_client -connect "127.0.0.1:$GW_PORT" -tls1_3 2>&1 || true)"
if echo "$HS" | grep -q "BEGIN CERTIFICATE"; then
  SERVED="$(echo "$HS" | openssl x509 -pubkey -noout | openssl pkey -pubin -outform DER | shasum -a 256 | cut -d' ' -f1)"
  [[ "$SERVED" == "$TLSFP" ]] || fail "served certificate key $SERVED does not match the pinned fingerprint $TLSFP"
  ok "TLS 1.3 handshake succeeds ($(echo "$HS" | grep -m1 -oE 'TLSv1\.3' || echo TLS 1.3)); the served key matches the fingerprint Origin puts in invitations"
else
  fail "TLS 1.3 handshake failed: $(echo "$HS" | tail -3)"
fi
HS12="$(echo | with_timeout 15 openssl s_client -connect "127.0.0.1:$GW_PORT" -tls1_2 2>&1 || true)"
echo "$HS12" | grep -q "BEGIN CERTIFICATE" && fail "TLS 1.2 was accepted" || ok "TLS 1.2 is refused"
CODE="$(curl -s -m 5 -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$GW_PORT/origin/v1/enroll" -d '{}' || true)"
[[ "$CODE" == "000" ]] && ok "cleartext HTTP to the gateway port gets no HTTP answer" || fail "cleartext request answered with HTTP $CODE"
set +e; curl -s -m 5 -o /dev/null "https://127.0.0.1:$GW_PORT/origin/v1/enroll"; rc=$?; set -e
[[ $rc == 60 || $rc == 35 ]] && ok "system trust refuses the self-signed gateway certificate (curl exit $rc): there is no accept-any path" || fail "unexpected curl result $rc"
cmd startPairing
python3 - "$AUTO/invitation.txt" "$WORK/forged.txt" <<'PY'
import sys, base64, json, os, hashlib
code = open(sys.argv[1]).read().strip()
body = code[len("hcgo2-"):]; body += "=" * (-len(body) % 4)
p = json.loads(base64.urlsafe_b64decode(body))
p["tfp"] = hashlib.sha256(os.urandom(32)).hexdigest()  # a certificate the gateway does not have
out = base64.urlsafe_b64encode(json.dumps(p).encode()).decode().rstrip("=")
open(sys.argv[2], "w").write("hcgo2-" + out)
PY
BEFORE_REQ="$(field requests)"
set +e; client enroll --code-file "$WORK/forged.txt" --profile wrongpin > "$V/logs/client-wrong-pin.log" 2>&1; rc=$?; set -e
grep -q "does not match the pinned" "$V/logs/client-wrong-pin.log" && [[ $rc != 0 ]] || fail "wrong pin was not refused (rc=$rc): $(cat "$V/logs/client-wrong-pin.log")"
cmd state
[[ "$(field requests)" == "$BEFORE_REQ" && "$(field invitationActive)" == "true" ]] || fail "a request reached Origin over an unpinned channel"
ok "an invitation with the wrong TLS pin is refused by the client before any request reaches Origin"
cmd cancelPairing

step "Pairing → enrollment request → approval → connection"
cmd startPairing
[[ -s "$AUTO/invitation.txt" ]] || fail "no invitation"
shot 04-pairing-invitation
client enroll --code-file "$AUTO/invitation.txt" --name "MacBook Pro test client" --request-execution --profile approved > "$V/logs/client-approved.log" 2>&1 \
  || fail "enroll failed: $(cat "$V/logs/client-approved.log")"
CHECK=$(grep -o 'CHECK CODE: [0-9]* [0-9]*' "$V/logs/client-approved.log" | cut -d' ' -f3-)
grep -q "refused by gateway: agent.execute" "$V/logs/client-approved.log" || fail "execution was not refused at enrollment"
ok "test client enrolled with check code $CHECK; agent.execute refused by the gateway"
cmd closeSheet
cmd sync
wait_for requests "awaiting_decision/$CHECK" "request awaiting decision"
ok "Origin shows the request awaiting decision with the same check code"
cmd select requests
cmd selectFirstRequest
shot 05-request-awaiting-decision
ENR=$(admin GET state | python3 -c 'import json,sys; print([e for e in json.load(sys.stdin)["enrollments"] if e["state"]=="pending_review"][0]["enrollmentId"])')
admin POST "enrollments/$ENR/approve" '{"capabilities":["connection.presence","device.status.report"],"note":"Verification run"}' >/dev/null
ok "approved $ENR on the development approver page API (presence + status report)"
cmd sync
client status --wait --profile approved > "$V/logs/client-approved-status.log" 2>&1 || fail "approved status: $(cat "$V/logs/client-approved-status.log")"
grep -q "execution authorised: no" "$V/logs/client-approved-status.log" || fail "execution must not be authorised"
ok "test client learned the approval; execution authorised: no"
client connect --count 3 --interval 1 --profile approved > "$V/logs/client-connect.log" 2>&1 || fail "connect: $(cat "$V/logs/client-connect.log")"
wait_for devices "active/connected" "device connected"
ok "device connected: $(field devices)"
cmd select devices
cmd selectFirstDevice
shot 06-device-connected

step "Rejected request"
cmd startPairing
client enroll --code-file "$AUTO/invitation.txt" --name "Unrecognised tablet" --profile rejected > "$V/logs/client-rejected.log" 2>&1 || fail "enroll (to reject) failed"
cmd closeSheet
cmd sync
ENR2=$(admin GET state | python3 -c 'import json,sys; print([e for e in json.load(sys.stdin)["enrollments"] if e["state"]=="pending_review"][0]["enrollmentId"])')
admin POST "enrollments/$ENR2/reject" '{"reason":"Not a device I recognise"}' >/dev/null
cmd sync
set +e; client status --wait --profile rejected > "$V/logs/client-rejected-status.log" 2>&1; rc=$?; set -e
[[ $rc == 2 ]] && grep -q "state: rejected" "$V/logs/client-rejected-status.log" || fail "rejection not reported to the client (rc=$rc)"
wait_for requests "=rejected/" "rejected request in Origin"
ok "rejection reached Origin and the test client (exit 2)"
cmd select requests
cmd selectFirstRequest
shot 07-request-rejected

step "Expired invitation and duplicate enrollment"
cmd setInvitationTTL 60
cmd startPairing
cp "$AUTO/invitation.txt" "$WORK/expiring.txt"
cmd closeSheet
echo "   waiting 62 s for the invitation to expire…"
sleep 62
set +e; client enroll --code-file "$WORK/expiring.txt" --name "Late device" --profile late > "$V/logs/client-expired.log" 2>&1; rc=$?; set -e
[[ $rc == 2 ]] && grep -qi "expired" "$V/logs/client-expired.log" || fail "expired invitation was not refused (rc=$rc): $(cat "$V/logs/client-expired.log")"
ok "expired invitation refused: $(grep -i expired "$V/logs/client-expired.log" | head -1)"
cmd setInvitationTTL 300
cmd startPairing
set +e; client enroll --code-file "$AUTO/invitation.txt" --profile approved > "$V/logs/client-duplicate.log" 2>&1; rc=$?; set -e
[[ $rc == 2 ]] && grep -q "already_enrolled" "$V/logs/client-duplicate.log" || fail "duplicate enrollment not refused (rc=$rc)"
ok "duplicate enrollment refused (already_enrolled); invitation consumed"
cmd closeSheet

step "Central outage"
admin POST outage '{"enabled":true}' >/dev/null
cmd sync
wait_for central "unreachable" "central unreachable"
[[ "$(field pairing)" == unavailable* ]] || fail "pairing should be unavailable during an outage"
ok "outage shown; pairing unavailable while central is down"
cmd select overview
shot 08-central-outage
admin POST outage '{"enabled":false}' >/dev/null
cmd sync
wait_for central "reachable(service" "central reachable again"
ok "central reachable again"

step "Disconnect and reconnect"
echo "   waiting 24 s without heartbeats…"
sleep 24
wait_for devices "active/disconnected" "device disconnected"
ok "device shown as disconnected"
cmd select devices
cmd selectFirstDevice
shot 09-device-disconnected
client connect --count 1 --profile approved >> "$V/logs/client-connect.log" 2>&1 || fail "reconnect failed"
wait_for activity "Device reconnected" "reconnect activity"
ok "device reconnected"

step "Revocation"
DEV_ID=$(admin GET state | python3 -c 'import json,sys; print([d for d in json.load(sys.stdin)["devices"] if d["status"]=="active"][0]["deviceId"])')
admin POST "devices/$DEV_ID/revoke" '{"reason":"Device reported lost"}' >/dev/null
cmd sync
wait_for devices "revoked/revoked" "device revoked in Origin"
set +e; client connect --count 1 --profile approved > "$V/logs/client-revoked.log" 2>&1; rc=$?; set -e
[[ $rc == 3 ]] && grep -q "device_revoked" "$V/logs/client-revoked.log" || fail "revoked device was not refused (rc=$rc)"
ok "revocation reflected in Origin; the device's next connection is refused (device_revoked)"
cmd select devices
cmd selectFirstDevice
shot 10-device-revoked
cmd select activity
shot 11-activity
cmd state
LEGACY_RECORDS="$(field legacyRecords)"; LEGACY_FP="$(field gatewayFingerprint)"
cp "$DATA/settings.json" "$WORK/settings-before-upgrade.json"

step "Upgrade: the same data folder opened by Origin 0.4 (gateway retired)"
cmd quit
sleep 1.5
APP_PID=""
rm -f "$AUTO/ready.json"
HCG_ORIGIN_DATA_DIR="$DATA" HCG_ORIGIN_AUTOMATION_DIR="$AUTO" HCG_ORIGIN_KEYCHAIN_SERVICE="$KC_SERVICE" \
  "$AUTO_APP/Contents/MacOS/HCGOrigin" > "$V/logs/app-retired.log" 2>&1 &
APP_PID=$!
for i in $(seq 1 60); do [[ -f "$AUTO/ready.json" ]] && break; sleep 0.5; done
[[ -f "$AUTO/ready.json" ]] || fail "automation build did not become ready (retired mode)"
cmd state
[[ "$(field connectorGateway)" == "retired" && "$(field listener)" == "retired" ]] || fail "0.4 did not start retired (gateway=$(field connectorGateway), listener=$(field listener))"
[[ "$(field legacyRecords)" == "$LEGACY_RECORDS" ]] || fail "legacy records changed: before $LEGACY_RECORDS, after $(field legacyRecords)"
[[ -n "$LEGACY_FP" && "$(field gatewayFingerprint)" == "$LEGACY_FP" ]] || fail "the gateway key changed or was lost"
cmp -s "$WORK/settings-before-upgrade.json" "$DATA/settings.json" || fail "settings changed on upgrade"
lsof -nP -a -p "$APP_PID" -iTCP -sTCP:LISTEN 2>/dev/null | grep -q LISTEN && fail "Origin 0.4 listens on a TCP port"
CODE="$(curl -s -m 3 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$GW_PORT/origin/v1/enroll" -k || true)"
[[ "$CODE" == "000" ]] || fail "something still answers on the old gateway port $GW_PORT (HTTP $CODE)"
ok "records ($LEGACY_RECORDS devices/requests), gateway key ${LEGACY_FP:0:16}… and settings preserved unchanged; nothing listens (port $GW_PORT free)"
ALLOW_FAIL=1 cmd startPairing
[[ "$(field ok)" == "false" ]] || fail "Origin 0.4 still pairs devices itself"
ok "Origin 0.4 refuses to pair devices itself: $(field error | cut -c1-120)"
# One signed request (no retry loop: `connect` retries forever by design), guarded by a 30 s limit.
client status --profile approved > "$V/logs/client-after-upgrade.log" 2>&1 & CPID=$!
for i in $(seq 1 60); do kill -0 "$CPID" 2>/dev/null || break; sleep 0.5; done
if kill -0 "$CPID" 2>/dev/null; then kill "$CPID" 2>/dev/null; wait "$CPID" 2>/dev/null; fail "legacy test client did not finish within 30 s"; fi
set +e; wait "$CPID"; rc=$?; set -e
[[ $rc != 0 ]] && ok "the legacy test client can no longer reach Origin (nothing listens): $(tail -1 "$V/logs/client-after-upgrade.log" | cut -c1-120)" \
  || fail "legacy client still reached Origin: $(cat "$V/logs/client-after-upgrade.log")"
wait_for central "reachable(service" "HCG account status from the Ecosystem API (GET /me)"
[[ "$(field centralService)" == *"/api/public/ecosystem/v1"* ]] || fail "retired Origin still points at another central API: $(field centralService)"
ok "central status comes from the Ecosystem API's GET /me ($(field centralService)), not the withdrawn hcg-origin-central/1"
cmd select overview
shot 16-overview-retired-gateway
cmd showLegacy
cmd select devices
cmd selectFirstDevice
shot 17-legacy-records-read-only
cmd showServer

if [[ -n "$HCG_SERVER_SRC" ]]; then
  step "Second device through HCG Server (real agents; second computer installed from the package HCG Server offers)"
  command -v go >/dev/null || fail "--hcg-server needs Go 1.25+ (https://go.dev/dl/)"
  HS="$WORK/hcg-server"; mkdir -p "$HS/pkg" "$HS/host" "$HS/second" "$HS/second-pkg"
  ARCH="$(uname -m)"; [[ "$ARCH" == x86_64 ]] && GOARCH=amd64 || GOARCH=arm64
  (cd "$HCG_SERVER_SRC" && go build -o "$HS/hcg-agent" ./cmd/hcg-agent && go build -o "$HS/hcgs-device" ./cmd/hcg-devicelink-testdevice \
     && VERSION=$(grep -o 'AgentVersion = "[^"]*"' contracts/v1/contracts.go | cut -d'"' -f2) \
     && stage=$(mktemp -d) && CGO_ENABLED=0 GOOS=darwin GOARCH=$GOARCH go build -trimpath -o "$stage/hcg-agent" ./cmd/hcg-agent \
     && cp config/config.sample.json docs/SECOND-DEVICE.md "$stage/" \
     && tar -C "$stage" -czf "$HS/pkg/hcg-agent-$VERSION-darwin-$GOARCH.tar.gz" hcg-agent config.sample.json SECOND-DEVICE.md \
     && echo "$VERSION" > "$HS/version") > "$V/logs/hcg-server-build.log" 2>&1 || fail "could not build HCG Server (see logs/hcg-server-build.log)"
  PKG="hcg-agent-$(cat "$HS/version")-darwin-$GOARCH.tar.gz"
  python3 - "$HS/pkg" "$PKG" "darwin/$GOARCH" "$(cat "$HS/version")" <<'PY'
import hashlib, json, os, sys
d, name, plat, ver = sys.argv[1:]
data = open(os.path.join(d, name), "rb").read()
json.dump([{"name": name, "platform": plat, "version": ver, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(), "support": "supported"}],
          open(os.path.join(d, "manifest.json"), "w"))
PY
  ok "built HCG Server $(cat "$HS/version") from $(cd "$HCG_SERVER_SRC" && git rev-parse --short HEAD) and its $PKG package (same layout as scripts/package-agent.sh, into a temporary folder)"
  # Test agents: temporary data folders, file credential store (no Keychain), their own loopback ports.
  HCG_PACKAGES_DIR="$HS/pkg" "$HS/hcg-agent" run --data-dir "$HS/host" --credential-store file --name "Verification host" \
    --admin-listen 127.0.0.1:47721 --peer-listen 127.0.0.1:47722 > "$V/logs/hcg-server-host.log" 2>&1 &
  HCGS_PID=$!
  for i in $(seq 1 60); do LINK="$("$HS/hcg-agent" admin-url --data-dir "$HS/host" --credential-store file 2>/dev/null || true)"; [[ "$LINK" == http* ]] && curl -sf http://127.0.0.1:47721/healthz >/dev/null && break; sleep 0.5; done
  [[ "$LINK" == http* ]] || fail "HCG Server host agent did not start"
  cmd connectServerLink "$LINK"
  wait_for server "reachable" "HCG Server connection"
  wait_for serverPackages "$PKG" "package offered by HCG Server"
  ok "Origin connected to HCG Server's owner API (127.0.0.1:47721) as the local owner; HCG Server offers $(field serverPackages)"
  cmd addDevice computer
  cmd serverInvitation
  shot 18-add-device-computer
  cmd savePackage "$PKG"
  tar -xzf "$(cat "$AUTO/package-path.txt")" -C "$HS/second-pkg"
  ok "Origin saved $PKG from HCG Server (SHA-256 verified against HCG Server's manifest) and it was unpacked as the second computer"
  "$HS/second-pkg/hcg-agent" run --data-dir "$HS/second" --credential-store file --name "Second Mac (verification)" \
    --admin-listen 127.0.0.1:47723 --peer-listen 127.0.0.1:47724 > "$V/logs/hcg-server-second.log" 2>&1 &
  SECOND_PID=$!
  for i in $(seq 1 60); do curl -sf http://127.0.0.1:47723/healthz >/dev/null && break; sleep 0.5; done
  SECOND_FP="$("$HS/second-pkg/hcg-agent" fingerprint --data-dir "$HS/second" --credential-store file 2>/dev/null | tail -1 | tr -d ' \n' | tr 'A-F' 'a-f')"
  "$HS/second-pkg/hcg-agent" join "$(cat "$AUTO/server-invitation.txt")" --data-dir "$HS/second" --credential-store file --wait=false \
    > "$V/logs/hcg-server-join.log" 2>&1 || fail "join failed: $(cat "$V/logs/hcg-server-join.log")"
  cmd closeAddDevice
  cmd serverSync
  wait_for serverComputersPending "Second Mac" "computer join request in Origin"
  cmd select requests
  shot 19-computer-request
  cmd approveFirstComputer "$SECOND_FP"
  ok "approved in Origin after comparing the key with the second computer's own \`hcg-agent fingerprint\` (${SECOND_FP:0:16}…), grant health.read only"
  for i in $(seq 1 40); do cmd checkFirstComputer; [[ "$(field serverComputers)" == *verified* ]] && break; sleep 0.5; done
  [[ "$(field serverComputers)" == *"enrolled-here/verified/health.read"* ]] || fail "second computer not verified: $(field serverComputers)"
  ok "HCG Server verified the second computer over pinned mutual TLS: $(field serverComputers)"
  cmd select devices
  shot 20-computer-enrolled
  "$HS/hcg-agent" link dev-mode on --i-approve-local-development-pairing --data-dir "$HS/host" --credential-store file > "$V/logs/hcg-server-devmode.log" 2>&1
  cmd serverInvitation
  mkfifo "$WORK/hcgdev.in" "$WORK/hcgdev.out"
  "$HS/hcgs-device" --fixture "$WORK/no-fixture.json" < "$WORK/hcgdev.in" > "$WORK/hcgdev.out" 2>"$V/logs/hcg-server-testdevice.log" &
  HCGDEV_PID=$!
  exec 7>"$WORK/hcgdev.in" 8<"$WORK/hcgdev.out"
  dev() { echo "$*" >&7; local line; IFS= read -r -t 30 line <&8 || fail "HCG Server test device did not answer '$1'"; echo "$line"; }
  PAIR=$(dev pair "$(cat "$AUTO/server-invitation.txt")" hcg.sentinel Verification_iPhone)
  echo "$PAIR" | grep -q '"ok":true' || fail "Device Link pairing request failed: $PAIR"
  cmd serverSync
  wait_for serverPending "Verification iPhone" "pending Device Link request in Origin"
  cmd select requests
  shot 21-app-request-local-development
  cmd approveFirstServerPairing
  echo "$(dev status)" | grep -q '"approved"' || fail "app not approved"
  echo "$(dev heartbeat)" | grep -q '"ok":true' || fail "approved app's heartbeat failed"
  ACT=$(dev action)
  echo "$ACT" | grep -q '"ok":false' || fail "action not refused: $ACT"
  ok "Device Link app (LOCAL DEVELOPMENT on this test server, not an HCG account) approved in Origin; heartbeat ok; action refused ($(echo "$ACT" | grep -o '"code":"[a-z_]*"'))"
  cmd revokeFirstComputer
  cmd revokeFirstServerDevice
  echo "$(dev heartbeat)" | grep -q "device_revoked" || fail "app revocation not enforced"
  cmd serverSync
  [[ "$(field serverComputers)" == *"/revoked/"* ]] || fail "computer not shown as removed: $(field serverComputers)"
  ok "removed the computer and revoked the app from Origin; HCG Server enforces both"
  cmd select activity
  shot 22-activity-hcg-server
  echo quit >&7; exec 7>&- 8<&-
  kill "$HCGS_PID" "$SECOND_PID" 2>/dev/null || true; HCGS_PID=""; SECOND_PID=""; HCGDEV_PID=""
fi

step "Background operation setting"
cmd setBackground true
cmd select settings
shot 12-settings-development
screencapture -x "$V/screenshots/13-fullscreen-menu-bar-status.png" 2>/dev/null || true
cmd setBackground false
ok "background operation toggled on (menu bar status shown) and off"

step "Secrets stay out of logs and state"
SECRETS=$(python3 - "$AUTO/invitation.txt" <<'PY'
import sys, base64, json
code = open(sys.argv[1]).read().strip()
body = code[len("hcgo2-"):]
body += "=" * (-len(body) % 4)
p = json.loads(base64.urlsafe_b64decode(body))
print(p["s"])
PY
)
if grep -rqF "$SECRETS" "$DATA" "$V/logs/app.log" "$V/logs/app-retired.log" 2>/dev/null; then fail "an invitation secret appears in Origin's data or log"; fi
if grep -rqF "hcgdev_tok_" "$DATA" "$V/logs/app.log" 2>/dev/null; then fail "a session token appears in Origin's data or log"; fi
if [[ -n "${LINK:-}" ]]; then
  SERVER_TOKEN="${LINK#*#token=}"
  if grep -rqF "$SERVER_TOKEN" "$DATA" "$V/logs/app.log" "$V/logs/app-retired.log" 2>/dev/null; then fail "HCG Server's owner token appears in Origin's data or log"; fi
  ok "HCG Server's owner token is in neither Origin's data folder nor its logs (it is kept in the Keychain only)"
fi
ok "no invitation secret or session token in Origin's data folder or log"

cmd quit
sleep 1
APP_PID=""
cp "$DATA/activity.jsonl" "$V/logs/origin-activity.jsonl" 2>/dev/null || true
admin GET state > "$V/logs/devservice-state.json" 2>/dev/null || true

step "Clean-up and preservation (after)"
cleanup
trap - EXIT
LEFT="$(leftovers | paste -sd+ - | bc)"
[[ "$LEFT" == "0" ]] && ok "all test Keychain items and TLS certificates were removed" || fail "$LEFT test certificate(s) left in the Keychain"
preservation_snapshot > "$V/logs/preservation-after.txt"
if [[ $ALLOW_RUNNING == 1 ]]; then
  note "preservation comparison skipped (normal HCG Origin was running)"
elif diff -u "$V/logs/preservation-before.txt" "$V/logs/preservation-after.txt" > "$V/logs/preservation-diff.txt"; then
  ok "your normal HCG Origin data, test-client and development-service folders and Keychain items are unchanged"
else
  fail "normal data or Keychain items changed — see logs/preservation-diff.txt"
fi

if [[ $SAVE == 1 ]]; then
  DEST="$ROOT/docs/verification/$CLASS-macos-$OS_VER-$SLUG"
  rm -rf "$DEST"; mkdir -p "$DEST"
  cp "$REPORT" "$V/environment.json" "$V/BUILD-INFO.txt" "$DEST/"
  cp -R "$V/screenshots" "$DEST/"
  ok "evidence copied to docs/verification/$(basename "$DEST") (review before committing)"
fi
echo
echo "ALL CHECKS PASSED" | tee -a "$REPORT"
echo "Report: $REPORT"
echo "Screenshots: $V/screenshots"
