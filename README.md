<img width="2172" height="724" alt="image" src="https://github.com/user-attachments/assets/330c40ca-eb66-439f-bdbe-1dd47d4e4cd9" />




# HCG Origin

**HCG Origin** is the owner's macOS management interface for **HCG Server**. You use it to add computers and HCG
apps through HCG Server, review and approve them, see what is enrolled and revoke access. Enrollment and
communication are HCG Server's job (computer pairing and Device Link). Identity, admission, permissions and
revocation belong to **HCG Connect + ERP**. Origin adds no pairing system, identity database or role system of its
own.

> Status: development build `0.4.0` (contract revision `hcg-origin-contract/4`). Origin's own Connector gateway
> (`hcg-origin/2`, 0.1–0.3) is **retired**. Existing records, keys and settings from it are kept read-only. HCG sign-in
> is unavailable until HCG issues Origin's HCG Connect client. Until then owner actions use HCG Server's owner
> credential on this Mac and are labelled "not an HCG account". Command execution is disabled. Not notarized.
> See [docs/RECONCILIATION.md](docs/RECONCILIATION.md).

## Responsibilities

| Component | Role |
|---|---|
| **HCG Origin** | Owner-facing management interface |
| HCG Server / Device Link | Enrollment and communication (computer pairing, Device Link `hcg.devicelink/1`) |
| Connector (`hcg-agent`, app `linkclient`) | Device-side enrollment |
| HCG Connect + ERP | Identity, admission, permissions, revocation |
| Agent Runtime | Separately authorised task execution. **Enrollment never grants command execution** |

## Adding a device

1. In Origin, choose **Devices → Add Device…** and pick *Another computer* or *An HCG app*.
2. *Computer*: Origin creates an HCG Server invitation. It lists the agent package for each platform with its
   support level (Windows x64 is a preview) and downloads the one you pick, checking its SHA-256. It shows the
   `hcg-agent join` command to run on that computer.
3. The computer's request appears under **Connection Requests**. Compare the fingerprint, choose permissions
   (read-only is the default and nothing can exceed the request) and approve. HCG Server records the decision.
4. *App*: the app pairs with HCG Server's Device Link. You approve it in Origin.
5. Revoke from **Devices**. HCG Server enforces the revocation immediately and tells the device.

Possessing an invitation or knowing a device name is never approval.

## Quick start on your Mac (Apple silicon)

Requirements: macOS 13+, Xcode or the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/F1r3srp3nt/HCG-Origin.git && cd HCG-Origin && git checkout claude/wonderful-galileo-ovhpbi
```

```bash
./scripts/build-macos-app.sh
```

```bash
open "build/release/HCG Origin.app"
```

First check what is on Origin's old port. This is read-only and stops nothing:

```bash
./scripts/diagnose-gateway.sh
```

To run the whole verified scenario on your Mac, quit HCG Origin first. Your normal data and Keychain items are
fingerprinted before and after the run and must be unchanged. `--hcg-server` adds a real second-computer enrollment:

```bash
./scripts/verify-on-mac.sh --expect-macos 27.0.1 --expect-chip "M4 Max" --hcg-server ../hcg-server
```

Step-by-step manual testing:
[docs/SETUP-AND-VERIFY.md](docs/SETUP-AND-VERIFY.md).

## Documentation

| Document | Contents |
|---|---|
| [docs/RECONCILIATION.md](docs/RECONCILIATION.md) | Origin vs HCG Server: the split, inventory of main and branches, the Mac questions, mapping, preservation, evidence |
| [docs/CENTRAL-HANDOFF.md](docs/CENTRAL-HANDOFF.md) | Handoff to the main HCG project (revision 4): `hcg.server` and `hcg.origin` registration, clients, organisation, audit, decisions |
| [docs/contract/hcg-origin-contract-4.json](docs/contract/hcg-origin-contract-4.json) | Machine-readable contract revision 4 (Origin's tests fail if code and file drift) |
| [docs/PROTOCOL.md](docs/PROTOCOL.md) | `hcg-origin/2` — **retired**; kept for the read-only legacy records |
| [docs/SETUP-AND-VERIFY.md](docs/SETUP-AND-VERIFY.md) | Build, run, manual and scripted verification |
| [docs/STATUS.md](docs/STATUS.md) | What is implemented, verified, development-only, and still blocked |
| [docs/NEXT-STEPS.md](docs/NEXT-STEPS.md) | Ordered next steps: your Mac, central registration, apps, execution (not started) |
| [docs/EXISTING-WORK.md](docs/EXISTING-WORK.md) | What was reused from HCG Server, Connect, ERP, Nexus, Terminal |

## Repository layout

```
Sources/HCGOrigin/              macOS app (SwiftUI)
Sources/HCGOriginCore/          engine, HCG Server owner client, central permissions, persistence, retired gateway (legacy)
Sources/HCGOriginProtocol/      wire contract: invitations, signed envelopes, replay guard, capabilities, central contract
Sources/HCGHTTP/                small portable HTTP/1.1 server and client
Sources/HCGCentralDevKit/       LOCAL DEVELOPMENT SERVICE (stand-in for central HCG/ERP — not HCG)
Sources/ConnectorTestKit/       DEVELOPMENT TEST CLIENT for the retired gateway (legacy regression only)
Sources/hcg-central-devservice/ command-line entry for the development service
Sources/hcg-connector-testclient/ command-line entry for the test client
Tests/                          protocol unit tests and end-to-end enrollment tests
scripts/                        build-macos-app.sh, verify-on-mac.sh, diagnose-gateway.sh (read-only)
Resources/                      Info.plist template, brand assets
```
