# CI verification — HCG Origin 0.4.0 on macOS 26.7.2 (Apple M1, virtual)

**This ran on a GitHub Actions hosted runner, not on your Mac.** Run
[47326733975](https://github.com/F1r3srp3nt/HCG-Origin/actions/runs/47326733975), commit `8085cab668d8`.
Every identity and permission decision came from the **local development service, not HCG**.

Result: **ALL CHECKS PASSED** (`report.md`). 58 Swift tests ran with 0 failures. Two were skipped: the HCG Server
tests, which need HCG Server binaries that CI cannot check out. They pass on Linux, see
`../linux-0.4-reconciliation/`.

New in 0.4.0:

- **The release app is retired.** It is launched through LaunchServices *with* `HCG_ORIGIN_LEGACY_CONNECTOR_GATEWAY=1`,
  opens no listening port and creates no gateway key. Release builds ignore the flag.
- **Upgrade preserves data.** A data folder and Keychain filled by the old gateway were reopened in retired mode.
  The records (1 device, 2 requests), the gateway key fingerprint and the settings files (`cmp`) are unchanged.
  Nothing listens on the old port, pairing is refused and the old test client is refused (`connection refused`).
  See screenshots `16-overview-retired-gateway.png` and `17-legacy-records-read-only.png`.
- **Central status comes from the Ecosystem API.** It is HCG's `GET /me` (here the development emulation), not the
  withdrawn `hcg-origin-central/1`.
- The HCG Server panel shows *Not connected*. The real second-computer enrollment (`--hcg-server`) is for your Mac.

Earlier runs of 0.4.0:
- 47311512287 (`6215145`) passed every step up to the upgrade check, then hung. The legacy client's `connect` retries
  forever when nothing listens, so the job hit its 45-minute limit. This was fixed in `1dfb5fb`.
- 47322330103 (`1dfb5fb`) passed, but its screenshot showed the Overview still labelled for the withdrawn central
  API. That was fixed in `9df2248`.
- 47324089606 (`9df2248`) passed, but showed "checking…" until *Check now*. That was fixed in `8085cab`, with an
  assertion added.
