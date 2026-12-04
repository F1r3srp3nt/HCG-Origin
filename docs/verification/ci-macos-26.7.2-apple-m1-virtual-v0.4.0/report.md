# HCG Origin — Mac verification report

**Environment: GitHub Actions hosted runner (CI) — NOT your Mac.**

| | |
|---|---|
| macOS | 26.7.2 (25G332) |
| Chip / model / memory | Apple M1 (Virtual) / VirtualMac2,1 / 7 GB |
| Architecture | arm64 |
| Commit | 8085cab668d8 |
| Date (UTC) | 2026-12-04T11:36:44Z |
| CI run | 47326733975 |

**Central service in every enrollment below: the LOCAL DEVELOPMENT SERVICE (not HCG, not ERP).**
Production HCG verification was not exercised: no HCG Connect client or central API has been issued.

### Environment
- PASS: results folder: build/verification/ci-macos-26.7.2-apple-m1-virtual-run47326733975-20261204T113644Z

### Your normal HCG Origin data and Keychain (before)
- PASS: recorded fingerprints of 9 normal items (hashes only, no secret values)

### Swift tests
- PASS: Executed 58 tests, with 2 tests skipped and 0 failures (0 unexpected) in 11.762 (11.797) seconds
- PASS: TLS transport tests ran (pinned TLS 1.3 end to end, wrong pin refused, cleartext refused, unpinned trust refused)

### Build
- PASS: release app: 0.4.0 (31) commit 8085cab668d8, arm64
- PASS: release app signature verifies (ad hoc)

### Release app launches through LaunchServices
- PASS: release app started through LaunchServices as the management interface
- PASS: the release app opens no listening port, even with HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1 set (its Connector gateway is retired; port 47712 stays free)
- PASS: the release app created no gateway key

### Local development service (NOT HCG)
- PASS: development service on 127.0.0.1:47811

### LEGACY regression: UI-automation build with the retired Connector gateway enabled explicitly
- NOTE: the scenario below exercises Origin's former hcg-origin/2 gateway only to prove its records survive the upgrade; it is not how devices enroll in 0.4
- PASS: app running (pid 7267): Version 0.4.0 (31) · commit 8085cab668d8 · UI-automation build

### Gateway port conflict: identified and recovered
- PASS: Origin reports the port conflict and names the owner: Port 47711 is already used by “Python” (process 7258, /opt/homebrew/Cellar/python@3.15/3.15.2/Frameworks/Python.framework/Versions/3.15/Resources/Python.app/Contents/MacOS/Python).
- PASS: the listener recovered automatically once the port was free (no restart, nothing else stopped)
- PASS: gateway self-test passed: a real pinned TLS 1.3 request to 127.0.0.1:47711 returned a correctly signed answer

### Production HCG is unavailable (nothing issued)
- PASS: pairing unavailable in production: unavailable: Production enrollment is unavailable: HCG Origin is not yet registered with HCG Connect and the central HCG Origin API does not…

### Development sign-in and gateway registration (LOCAL DEVELOPMENT SERVICE)
- PASS: signed in to the development service; gateway ID issued centrally: hcgdev_gw_809bc3900fed4296a6

### Encrypted transport (hcg-origin/2)
- PASS: TLS 1.3 handshake succeeds (TLSv1.3); the served key matches the fingerprint Origin puts in invitations
- PASS: TLS 1.2 is refused
- PASS: cleartext HTTP to the gateway port gets no HTTP answer
- PASS: system trust refuses the self-signed gateway certificate (curl exit 60): there is no accept-any path
- PASS: an invitation with the wrong TLS pin is refused by the client before any request reaches Origin

### Pairing → enrollment request → approval → connection
- PASS: test client enrolled with check code 332 839; agent.execute refused by the gateway
- PASS: Origin shows the request awaiting decision with the same check code
- PASS: approved hcgdev_enr_df1dbf791405504c89 on the development approver page API (presence + status report)
- PASS: test client learned the approval; execution authorised: no
- PASS: device connected: hcgdev_dev_80442133c70309d7c2=active/connected

### Rejected request
- PASS: rejection reached Origin and the test client (exit 2)

### Expired invitation and duplicate enrollment
- PASS: expired invitation refused: error: The invitation has expired. Ask for a new one in HCG Origin.
- PASS: duplicate enrollment refused (already_enrolled); invitation consumed

### Central outage
- PASS: outage shown; pairing unavailable while central is down
- PASS: central reachable again

### Disconnect and reconnect
- PASS: device shown as disconnected
- PASS: device reconnected

### Revocation
- PASS: revocation reflected in Origin; the device's next connection is refused (device_revoked)

### Upgrade: the same data folder opened by Origin 0.4 (gateway retired)
- PASS: records (1/2 devices/requests), gateway key bc7133679528ad71… and settings preserved unchanged; nothing listens (port 47711 free)
- PASS: Origin 0.4 refuses to pair devices itself: Origin no longer runs a pairing gateway of its own. Add devices through HCG Server: Add Device creates an HCG Server inv
- PASS: the legacy test client can no longer reach Origin (nothing listens): error: Gateway not reachable at 127.0.0.1:47711 — Not reachable: connection refused
- PASS: central status comes from the Ecosystem API's GET /me (http://127.0.0.1:47811/api/public/ecosystem/v1), not the withdrawn hcg-origin-central/1

### Background operation setting
- PASS: background operation toggled on (menu bar status shown) and off

### Secrets stay out of logs and state
- PASS: no invitation secret or session token in Origin's data folder or log

### Clean-up and preservation (after)
- PASS: all test Keychain items and TLS certificates were removed
- PASS: your normal HCG Origin data, test-client and development-service folders and Keychain items are unchanged
ALL CHECKS PASSED
