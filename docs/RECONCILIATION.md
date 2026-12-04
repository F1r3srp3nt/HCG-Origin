# Reconciling HCG Origin with HCG Server (Origin 0.4.0, 4 Dec 2026)

Origin 0.1–0.3 ran its own pairing gateway (`hcg-origin/2` on 127.0.0.1:47700) and proposed its own central
API (`hcg-origin-central/1`). HCG Server already does both jobs through Device Link and computer pairing.
Origin 0.4.0 retires its gateway and central API. It becomes the owner's management interface for HCG Server.

## 1. The split

| Component | Role | What it owns |
|---|---|---|
| **HCG Origin** (macOS) | Owner-facing management interface | Nothing authoritative. It shows HCG Server's computers, pairings, installations and agent packages. Owner actions (invite, approve, reject, revoke, check) go to HCG Server's loopback owner API with HCG Server's own owner credential |
| **HCG Server / Device Link** | Enrollment and communication | Device keys and signatures, invitations, join and pairing requests, approval records, grants, revocation, peer notification, Device Link transport `hcg.devicelink/1`, its audit records |
| **Connector** (`hcg-agent` on another computer; HCG apps via `linkclient`) | Device-side enrollment | Its own device key, the join or pair request, the fingerprint the owner compares |
| **HCG Connect + ERP** (main site) | Identity, admission, permissions, revocation | Accounts, `/me`, `/check`, `/access`, product registry, ERP App Access grants. Founder policy never enables disabled features |

Origin creates no identity database, role system or licensing authority. It does not decide whether a device is
admitted. It forwards an owner decision that HCG Server and, where configured, HCG Connect + ERP must also accept.

## 2. Inventory: what reached main and what is still on branches (checked 4 Dec 2026)

| Repository | `main` | Branches with unmerged integration work |
|---|---|---|
| HCG Server (private) | `d36efba`. Includes Device Link (`internal/devicelink/*`, `linkclient`), computer pairing, `internal/agent/packages.go`, `docs/SECOND-DEVICE.md` and the Device Link test device (`88b977a`, merged) | `claude/lucid-mendel-egzyd6` `e2775d6` (+1, another session, 4 Dec 09:25): real agent packages incl. Windows x64 zip (preview), `verify-agent-packages.py`, platform matrix, read-only default grant (`health.read`, `files.read`), `hcg-agent network lan\|loopback`. **Not on main.** `claude/add-device-origin-role` `6a77e1c` (+1 on `e2775d6`, this work, draft PR F1r3srp3nt/HCG-Server#11). `claude/hcg-server-macos-build` `9767e07` (+2, behind 58) |
| HCG Origin (public) | `af48301` (0.1) | `claude/wonderful-galileo-ovhpbi`: 0.2–0.3 at `9599b6d`, 0.4 on top (this change). Draft PR F1r3srp3nt/HCG-Origin#1 |
| Main site `hakmicapitalgroup` | `313a569`. Includes HCG Connect, `/me`, `/access`, `/check`, the Founder product ownership policy, the shared product access contract, Sentinel's native client registration and the Device Link response handoff (`docs/hcg-server/device-link-handoff.md`, `7c8551d`) | `claude/hcg-origin-registration` (`5cfe09a` → revision 4 in this change), draft PR F1r3srp3nt/hakmicapitalgroup#1. **`hcg.server`, `devicelink.*` and `hcg.origin` are not registered on main.** `docs/hcg-server/registry-review.sql` Part A has not been applied |
| Agent Runtime | `0e4a20e` | `docs/CONNECTIVITY.md` exists **only** on `claude/brave-rubin-7vwtg1` `2dce974` (PR #1). Branch `claude/future-agents-local-client` `41a5fa2` was not reviewed here |
| Nexus / Terminal / Sentinel | — | Nexus `c39bbb5` and Terminal `f7c0309` on `claude/lucid-mendel-egzyd6`; Sentinel main = `a572155`. These are the Device Link app clients. This session can read their refs but not their contents (GitHub API 403) |

## 3. On the Mac: the listener port and duplicate gateway

No Mac was attached to this session, so neither question could be checked on the machine. What follows comes from
the code. `scripts/diagnose-gateway.sh` answers both questions on the Mac and changes nothing:

```
scripts/diagnose-gateway.sh            # read-only; kills nothing
```

**Q1. Which process holds Origin's configured port (default 47700)?** Nothing in HCG Server uses 47700. HCG Server's agent
listens on 127.0.0.1:7600 (owner API and console) and 7610 (peer) by default; its actual addresses are recorded in
its `runtime.json`. So the port is held
by either:

- another copy of Origin ≤ 0.3, whose own gateway this was; or
- an unrelated program.

The script names the process, its path and its version, and says which of the two it is. Do not stop an
unrelated program. Origin ≤ 0.3 can be quit normally from its menu.

**Q2. Is Origin starting a duplicate or obsolete gateway?** For ≤ 0.3: **yes**. It always started its own
`hcg-origin/2` listener and pairing flow, which duplicates HCG Server's computer pairing and Device Link. For 0.4:
**no**. Origin opens no listening socket, creates no gateway key and does not sync with the withdrawn central API.
Tests check this on Linux. On macOS, `verify-on-mac.sh` checks it with `lsof`.

## 4. How each concern maps onto the existing Device Link contract

| Concern | Before (Origin ≤ 0.3) | Now (Origin 0.4 → HCG Server) |
|---|---|---|
| Device identity | Origin's gateway key plus Connector keys stored by Origin | The device's own key, held by `hcg-agent` or the app's `linkclient`. HCG Server stores the public key and fingerprint. Origin shows the fingerprint and requires the owner to confirm they compared it |
| Invitations | `HCGO2-…` codes from Origin's gateway | HCG Server invitations (`POST /api/v1/pairing/invitations`). Origin's Add Device sheet creates them and lists the matching agent packages (SHA-256 verified on download) |
| Approval | Origin's own request queue | Computers: `POST /api/v1/pairing/requests/{id}/approve` with a grant that cannot exceed what was requested, read-only by default. Apps: `POST /api/v1/link/pairings/{id}/approve`. Both are recorded by HCG Server. Origin attributes the decision to the signed-in HCG account, or otherwise to "the local owner of this Mac (HCG Server owner credential; not an HCG account)" |
| Revocation | Origin's local block or central device status | `DELETE /api/v1/devices/{id}` and Device Link installation revoke. HCG Server enforces them (`device_revoked`) and notifies the peer. Origin never blocks a revoke because of an outage or a missing sign-in |
| Permissions | Ten proposed `origin.*` keys covering the gateway | `devicelink.*` on product `hcg.server` decide what a device and app may do (HCG Server asks `/check`). Four `origin.*` keys decide what a person may do in Origin (§6 of CENTRAL-HANDOFF) |
| Audit | `gateway.*` events sent to `hcg-origin-central/1` | HCG Server's records are authoritative. Origin keeps its own `gateway.server.*` events in the activity log and a local outbox, because no central audit endpoint exists (handoff item O-A1) |
| Execution | Disabled | Still disabled. No grant Origin can send contains execution. `origin.actions.approve` is never requested. Local-development installations hold no `link.actions.request` (HCG Server answers `permission_denied`) |

## 5. Preserving enrolled devices, keys and settings

Upgrading to 0.4 deletes and rewrites nothing:

- `state.json` (devices, requests, grants) stays byte-for-byte unchanged and is shown read-only under "Kept from
  the retired gateway".
- The gateway key stays in the Keychain. `GatewayIdentity.loadExisting` reads it only to display its fingerprint
  and never creates a new one.
- Settings stay unchanged.
- HCG Server's owner credential stays in HCG Server's own Keychain item. Origin reads it and never copies it into
  files or logs.

Tests: `RetiredGatewayTests` (Linux) and the "Upgrade" step of `scripts/verify-on-mac.sh`. That step uses the same
data folder and Keychain, compares settings with `cmp`, checks the fingerprint is unchanged and checks that nothing
is listening on the old port.

To use the old gateway for a regression run there is `HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1`. It takes effect
**only in UI-automation builds and tests**. Release builds ignore it.

## 6. Verification: a real second-device enrollment

`SecondDeviceEnrollmentTests.testRealSecondComputerAndAppEnrollThroughHCGServer` runs two real `hcg-agent`
processes (HCG Server `6a77e1c`) and the real Device Link test device, with Origin as the owner interface:

1. HCG Server offers its packages (5 on Linux, Windows x64 zip marked preview).
2. Origin saves `hcg-agent-0.1.0-linux-amd64.tar.gz`, SHA-256 and size checked.
3. The second agent generates its own key and sends a join request asking for `health.read` and `files.read`.
4. Origin refuses a wrong fingerprint and refuses a grant the device did not request (`files.write`).
5. Origin approves with `health.read` only, attributed to the local owner.
6. The second agent reports `enrolled-there`, and HCG Server's check reports `verified=true`.
7. A local-development app pairing is approved and its heartbeat succeeds. Its action request is refused (`permission_denied`).
8. Origin revokes both. HCG Server enforces `device_revoked` and the peer is told.
9. Events are recorded in Origin's audit outbox, and Origin keeps the retired state after a restart.

Limits, stated plainly:

- Both agents ran on one Linux host over loopback, not on two physically separate machines.
- HCG Connect identities were local development (labelled as such), not real HCG accounts.
- The macOS run (`scripts/verify-on-mac.sh --hcg-server <src>`) does the same through the real Origin app on a
  Mac. It was not run in this session because no Mac was attached.

## 7. Remaining blockers

See `docs/STATUS.md` → "Blockers" and `docs/CENTRAL-HANDOFF.md` revision 4 → decisions.
