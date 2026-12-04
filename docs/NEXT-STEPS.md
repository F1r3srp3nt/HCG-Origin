# Next steps after 0.4.0 (Origin as HCG Server's management interface)

Order matters: each step depends on the one before it. Nothing here enables command execution until step 5, and
step 5 needs explicit Owner approval.

## 1. Close the local gap on your Mac (you)

1. Run `scripts/diagnose-gateway.sh`. It is read-only. It names the process on Origin's old port and says whether
   that process is an old Origin gateway. Quit an old Origin from its menu. Do not stop an unrelated program.
2. Install 0.4.0 and run `scripts/verify-on-mac.sh --expect-macos 27.0.1 --expect-chip "M4 Max" --hcg-server <hcg-server checkout>`.
   It checks:
   - that Origin no longer listens;
   - that your old devices, key and settings are unchanged;
   - one real second-computer enrollment through HCG Server, plus a Device Link app.
3. To add a **physically separate** computer:
   - On the Mac, run `hcg-agent network lan`. This is your decision; the default is this Mac only.
   - In Origin, choose Add Device → Another computer and save the package for that computer.
   - On that computer, run the join command shown.
   - In Origin, compare the fingerprint and approve with read-only permissions.

## 2. Central registration (Owner, main site)

1. Apply Part A + A2 for `hcg.server` (seven `devicelink.*` keys, all disabled) and register `hcg.origin` with
   four keys (draft PR F1r3srp3nt/hakmicapitalgroup#1). Keep `origin.actions.approve` and
   `devicelink.actions.request` disabled. Decide Part B (D-S3).
2. Issue the **development** HCG Connect clients:
   - Origin (D-O2);
   - HCG Server's apps (D-S1).
   Grant yourself `origin.app.access`, `origin.devices.manage` and `origin.audit.read`.
3. Decide D-O4 (several organisations) and O-A1 (audit source).
4. Run acceptance tests C11–C16 with a real account. Production values go into a production build only after
   that.

## 3. Devices that use HCG Server Device Link (HCG Terminal, iPhone/iPad apps, Sentinel)

Device Link (`hcg.devicelink/1`) already does what these devices need: pairing by invitation, a device key per
installation, pinned TLS 1.3, signed requests, replay protection, HCG token and ERP `/check`, presence, revocation.
Origin is the owner's review and inventory console for it.

* **HCG Terminal** (`hcg.terminal`): vendor the Swift `HCGDeviceLink` client (`scripts/vendor-devicelink.sh` in
  HCG Server), add a “Pair with HCG Server” screen that takes the invitation code Origin shows, and use
  `devicelink.*` presence and report-sharing capabilities only. Do **not** add a shell or command surface; Terminal's
  terminal features must stay local to the Terminal device until step 5.
* **Prerequisites on HCG Server:** Device Link and the test device are on `main` (`d36efba`). Still to merge:
  packages and read-only defaults (`e2775d6`, branch `claude/lucid-mendel-egzyd6`), then Add Device
  (F1r3srp3nt/HCG-Server#11). Fix H-1 (`org_id: null`). Register `hcg.server` and its `devicelink.*` features centrally
  (`docs/hcg-server/registry-review.sql` plus A2, still PROPOSED). Add each app (`hcg.terminal`, `hcg.sentinel`, …) to the
  agent's allowed-app list as its HCG Connect client is issued.
* **Origin as a Device Link installation** (so the Mac itself is registered centrally through the `hcg.origin` client)
  needs `hcg.origin` in that allowed-app list and the Origin client from step 2.

## 4. Devices that use HCG Connector (`hcg-origin/2`)

The Connector app does not exist yet. `docs/PROTOCOL.md` §9 is its checklist. The development test client is the
reference. Production enrollment additionally needs the central API `hcg-origin-central/1` (D-O5) and the ERP
workflow. Decide per device family whether it should use Connector → Origin or Device Link → HCG Server; running both
for the same device is not recommended.

## 4. Computers (HCG Server pairing) and the retired Connector

Other computers enroll with `hcg-agent join` against an HCG Server invitation. Packages are listed in Add Device:
- macOS arm64/amd64 and Linux amd64/arm64 are supported;
- Windows x64 is a **preview**.

The `hcg-origin/2` Connector protocol is retired. No Connector app will be built for it. Any device family that
needs enrollment uses HCG Server: computer pairing for computers, Device Link for HCG apps.

## 5. Agent Runtime and remote actions (needs explicit Owner approval; not started)

Execution stays disabled in four independent places:

| Place | State |
|---|---|
| Origin's build | `ExecutionPolicy.enabledInThisBuild = false` |
| Central | `origin.actions.approve` and `devicelink.actions.request` proposed disabled (not registered yet) |
| Device Link | action registry empty, so every action returns `action_execution_disabled` |
| Devices | no command surface |

Enabling a first action needs a written design covering:

* a named, allow-listed action (no shell, no free-form commands) with typed parameters;
* central authorization per action and per device (`origin.actions.approve` enabled for named members only, plus a
  Device Link action feature). A licence or Founder status must never be enough;
* local approval on the **target device** by its owner, every time, showing the exact action and parameters;
* a signed, single-use, short-lived action request bound to the device key, with replay protection;
* full audit centrally, on Origin and on the device, plus immediate revocation.

The Agent Runtime repository has only a README on `main`. `docs/CONNECTIVITY.md` is on branch
`claude/brave-rubin-7vwtg1`. Its authorization contract has to be written and merged first. Origin will implement
only its side of that contract, and only after the Owner approves.
