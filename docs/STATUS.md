# HCG Origin — status

Version **0.4.0**, 4 Dec 2026. Contract revision `hcg-origin-contract/4`:
- Connector protocol `hcg-origin/2`: **retired**.
- Central API `hcg-origin-central/1`: **withdrawn**.
- Device Link `hcg.devicelink/1`: owned by HCG Server.
- Four Origin feature keys: PROPOSED.

## What 0.4.0 changes

Origin is now the **owner-facing management interface for HCG Server**. It is no longer a second pairing system.
See [RECONCILIATION.md](RECONCILIATION.md).

| Area | State | Details |
|---|---|---|
| Own Connector gateway | **Retired** | No listener and no new gateway key. Old records, the old key and old settings are kept read-only. The old gateway can be re-enabled only in automation builds and tests |
| Add Device | IMPLEMENTED | One sheet for two cases. *Another computer*: HCG Server invitation, agent packages for each platform with support level, SHA-256-verified download and the join command. *An HCG app*: Device Link status |
| Computers (HCG Server pairing) | IMPLEMENTED | Review with fingerprint confirmation. The grant cannot exceed the request and defaults to read-only. Approve, reject, check and revoke |
| Device Link apps | IMPLEMENTED (from 0.3) | Local-development pairings are labelled "not an HCG account". Action requests are refused |
| Owner authority | IMPLEMENTED | Signed in: central `/check` (fail closed). Not signed in: the local owner using HCG Server's owner credential, labelled as such. Sign-in becomes mandatory once Origin's client is configured |
| `/check` organisation | IMPLEMENTED (dev) | `org_id` is the caller's organisation from `GET /me`. The zero UUID is never sent, because Origin's features are operational and Founder ownership does not decide them |
| Production prerequisites | 4 values, none issued | HCG Connect client ID, redirect URI, issuer and Ecosystem API base. The account comes from `/me` |
| Audit | Local | Activity log and a local outbox. No central endpoint exists (O-A1) |
| Execution | Disabled | No grant contains it. `origin.actions.approve` is never requested |

## Evidence, by environment (kept separate)

| Environment | What ran | Result |
|---|---|---|
| Linux container | `swift test`: 53 tests. They include the retired gateway (no listener, legacy data preserved byte-for-byte, no new key), organisation choice, and **a real second-computer enrollment through HCG Server** (two real `hcg-agent` processes at HCG Server `6a77e1c`, the real Device Link test device, the real package download) | **PASS**, 53/53, 0 skipped. Both agents ran on one host over loopback, with local-development identities |
| **CI: GitHub `macos-latest`** (macOS 26.7.2, Apple M1 virtual) | `scripts/verify-on-mac.sh`: release app retired even with the legacy flag; legacy regression; upgrade keeps records, key and settings; central status from `GET /me` | **PASS**: run [47326733975](https://github.com/F1r3srp3nt/HCG-Origin/actions/runs/47326733975), commit `8085cab`, 58 tests (2 HCG Server tests skipped); [evidence](verification/ci-macos-26.7.2-apple-m1-virtual-v0.4.0/) |
| CI with HCG Server | — | **NOT RUN.** CI cannot check out the private HCG Server repository |
| Your MacBook Pro M4 Max, macOS 27.0.1 | `diagnose-gateway.sh`, then `verify-on-mac.sh --hcg-server <src>` | **NOT RUN.** No Mac was attached to this session |

Every identity and permission decision in these runs came from **local development stand-ins, not HCG**.

0.3.0 evidence (macOS CI run 44943555051, 50 tests) is still valid for the legacy gateway; see
[verification/](verification/).

## Encrypted transport (0.2.0)

| Requirement | State |
|---|---|
| TLS 1.3 only, Connector → Origin | Implemented (Network.framework server; URLSession client); TLS 1.2 refused |
| Gateway authenticated by the pairing fingerprint | Invitation `tfp` pins SHA-256 of the certificate SPKI; client accepts nothing else |
| No accept-any fallback | Pin mismatch aborts before any request; unpinned clients fail system trust; Linux client refuses pinned TLS instead of skipping it |
| Signed messages, invitation expiry, replay protection | Retained unchanged; signed responses also carry the TLS fingerprint (channel binding) |
| Local-network pairing | Refuses to start without TLS; admits loopback and private addresses only. Not yet exercised with a second physical device |
| Gateway TLS key | P-256 in the login Keychain, self-signed 10-year certificate; identity key stays in the Secure Enclave |

**Found and fixed by CI:** the first macOS run (44932308046) timed out on the app's TLS port while the TLS unit
tests passed. The verification script's two app instances used Keychain labels where one was a prefix of the other,
and the identity lookup could return the other build's key, whose use stalls on a Keychain access prompt.
Origin now uses an identity only if its certificate subject equals the label exactly, and the script's labels are
distinct; the next run passed.

## Implemented (unchanged from 0.1.0 unless noted)

App sections (Overview, Connection Requests, Devices, Activity, Account & Settings) · explicit Start Pairing,
single-use 5-minute invitations with QR · enrollment forwarding with retries · approval, rejection, expiry,
duplicate handling · heartbeat connection, disconnect/reconnect · revocation and local block · **admission
freshness (new): connections refused when central has not confirmed admission for 15 minutes and after restart** ·
execution never granted · secrets only in the Keychain · background operation with menu bar status · HCG Connect
PKCE code present but unavailable · labelled development service and test client · **contract file with drift test (new)**.

## Blockers and remaining work

1. **Your Mac.** No Mac was attached, so the port owner and the duplicate gateway were not observed directly.
   Run `scripts/diagnose-gateway.sh` (read-only), then `scripts/verify-on-mac.sh --hcg-server <HCG Server checkout>`.
2. **A physically separate second device.** Enrollment was verified with two agents on one host. A second machine
   needs `hcg-agent network lan` on the host (owner decision; the default is loopback only).
3. **HCG Server branches.** `e2775d6` (packages, read-only defaults) and `6a77e1c` (Add Device / Origin role,
   draft PR F1r3srp3nt/HCG-Server#11) are not on `main`. HCG Server CI has no runners.
4. **Central registration (Owner).** `hcg.server` with seven `devicelink.*` keys and `hcg.origin` with four keys
   are not registered. See the draft PR F1r3srp3nt/hakmicapitalgroup#1 and [CENTRAL-HANDOFF.md R4](CENTRAL-HANDOFF.md).
5. **HCG Connect clients.** None issued for Origin (D-O2) or HCG Server's apps (D-S1). Until then Origin acts as
   the local owner, and sign-in, `/me` and `/check` are verified only against the development service.
6. **Organisation choice** for people in several organisations, and confirmation that people without an organisation get no Origin features (D-O4). **HCG Server H-1:** it sends `org_id: null`
   for personal boundaries.
7. **Central audit** (O-A1). No endpoint exists, so events stay on the Mac and in HCG Server.
8. **Agent Runtime `docs/CONNECTIVITY.md`** exists only on branch `claude/brave-rubin-7vwtg1`.
9. **HCG Server web UI** has no Device Link requests list. Approve apps in Origin, the Mac app or `hcg-agent link approve`.
10. **Distribution.** Developer ID signing and notarisation are not set up. **Repository visibility:** still public.
11. Command execution and remote actions stay disabled everywhere until separately authorised.

