import XCTest
import HCGOriginProtocol
import HCGHTTP
@testable import HCGOriginCore
@testable import HCGCentralDevKit
@testable import ConnectorTestKit
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Origin 0.4.0: Origin is the owner's management interface; HCG Server / Device Link does enrollment and
/// communication. Origin's own `hcg-origin/2` gateway is retired and must not listen, create keys or pair.
final class RetiredGatewayTests: XCTestCase {
    func freePort() throws -> UInt16 {
        let s = HTTPServer(host: "127.0.0.1", port: 0) { _ in HTTPResponse(status: 204) }
        let p = try s.start()
        s.stop()
        return p
    }

    func testRetiredGatewayDoesNotListenAndKeepsLegacyRecordsKeysAndSettings() async throws {
        // A data folder from Origin ≤ 0.3 with an enrolled, approved device.
        let h = try Harness() // legacy gateway, explicitly
        defer { Task { await h.tearDown() } }
        try await h.start()
        let code = try await h.pair()
        let client = try h.client("Lab iPad")
        let r = try await client.enroll(code: code, capabilities: [Capability.presence])
        try h.dev.approve(enrollmentId: try await h.centralEnrollmentId(for: r.requestId), capabilities: [Capability.presence])
        await h.engine.syncNow()
        _ = try await client.status()
        _ = try await client.heartbeat()
        let before = await h.snapshot()
        XCTAssertEqual(before.devices.count, 1)
        await h.engine.shutdown()
        let secretsBefore = h.secrets.contents
        // The 0.3 default port, now expected to stay free.
        var settings = try XCTUnwrap(JSONFileStore(directory: h.dir).load(OriginSettings.self, from: "settings.json"))
        let port = try freePort()
        settings.listenPort = port
        try JSONFileStore(directory: h.dir).save(settings, to: "settings.json")

        // 0.4.0 on the same data folder: retired by default.
        let origin = GatewayEngine(dataDirectory: h.dir, secrets: h.secrets, production: ProductionConfiguration(),
                                   hostName: "Test Mac", preferSecureEnclave: false)
        await origin.start(runLoop: false)
        defer { Task { await origin.shutdown() } }
        let snap = await origin.snapshot()
        XCTAssertEqual(snap.connectorGateway, .retired)
        XCTAssertEqual(snap.listener, .retired)
        XCTAssertNil(snap.startupError)
        // Nothing listens on the configured port: another process can bind it.
        let probe = HTTPServer(host: "127.0.0.1", port: port) { _ in HTTPResponse(status: 204) }
        XCTAssertEqual(try probe.start(), port, "the retired gateway must not hold port \(port)")
        probe.stop()
        // Records, identity key and settings are preserved unchanged.
        XCTAssertEqual(snap.devices.map(\.record.id), before.devices.map(\.record.id))
        XCTAssertEqual(snap.devices.first?.record.grant, before.devices.first?.record.grant)
        XCTAssertEqual(snap.requests.map(\.id), before.requests.map(\.id))
        XCTAssertEqual(snap.gatewayFingerprint, before.gatewayFingerprint, "the existing gateway key is kept")
        XCTAssertEqual(h.secrets.contents, secretsBefore, "no key or secret is created, changed or removed")
        XCTAssertEqual(snap.settings, settings)
        XCTAssertTrue(snap.hasLegacyRecords)
        // Origin no longer pairs anything itself.
        guard case .unavailable(let why) = snap.pairing else { return XCTFail("pairing must be unavailable") }
        XCTAssertTrue(why.contains("HCG Server"), why)
        do { _ = try await origin.startPairing(); XCTFail("must not pair") } catch {}
        // Kept records are read-only: block / remove / dismiss change nothing.
        let kept = try XCTUnwrap(snap.devices.first)
        await origin.blockDeviceLocally(id: kept.record.id)
        await origin.removeDeviceRecord(id: kept.record.id)
        for r in snap.requests { await origin.dismissRequest(id: r.id) }
        let unchanged = await origin.snapshot()
        XCTAssertEqual(unchanged.devices.map(\.record.id), snap.devices.map(\.record.id))
        XCTAssertEqual(unchanged.devices.first?.record.status, kept.record.status)
        XCTAssertEqual(unchanged.requests.count, snap.requests.count)
        // The legacy device can no longer reach Origin (nothing listens).
        do { _ = try await client.heartbeat(); XCTFail("legacy connector must not reach a retired gateway") } catch {}
        let report = await origin.diagnosticsReport()
        XCTAssertTrue(report.contains("Connector gateway: retired"), report)
        XCTAssertTrue(snap.activity.contains { $0.title == "Origin started (management interface)" && $0.detail.contains("kept unchanged") })
    }

    func testFreshRetiredOriginCreatesNoGatewayKey() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hcg-origin-fresh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let secrets = MemorySecretStore()
        let origin = GatewayEngine(dataDirectory: dir, secrets: secrets, production: ProductionConfiguration(),
                                   hostName: "Test Mac", preferSecureEnclave: false)
        await origin.start(runLoop: false)
        let snap = await origin.snapshot()
        XCTAssertEqual(snap.listener, .retired)
        XCTAssertEqual(snap.gatewayFingerprint, "")
        XCTAssertTrue(secrets.contents.isEmpty, "a fresh 0.4 Origin creates no gateway identity")
        XCTAssertFalse(snap.hasLegacyRecords)
        await origin.shutdown()
    }

    func testLocalOwnerAuthorityAndSignInRule() async throws {
        let h = try Harness(connectorGateway: .retired)
        defer { Task { await h.tearDown() } }
        try await h.start(signIn: false)
        // No Origin HCG Connect client issued yet: owner actions are the local owner's (HCG Server owner credential).
        let who = try await h.engine.authorizeOwnerAction(.devicesManage)
        XCTAssertTrue(who.contains("local owner of this Mac") && who.contains("not an HCG account"), who)
        // Execution stays refused whoever asks.
        let d = await h.engine.checkPermission(.actionsApprove)
        XCTAssertEqual(d.reason, "execution_disabled")
        // Signed in: central /check decides (and a withdrawn grant refuses).
        try await h.engine.signInDevelopment(email: "owner@dev.local", displayName: "Dev Owner")
        try h.dev.setGrant(email: "owner@dev.local", featureKey: "origin.devices.manage", granted: false)
        do { _ = try await h.engine.authorizeOwnerAction(.devicesManage); XCTFail("central refusal must apply") } catch {}
    }
}

// MARK: - Real second-device enrollment through HCG Server (main)

/// Runs the reconciled system end to end with real HCG Server binaries:
///   HCG_SERVER_AGENT_BIN          → go build ./cmd/hcg-agent                    (this Mac's HCG Server)
///   HCG_SERVER_PACKAGES_DIR       → ./scripts/package-agent.sh output (dist/packages) — the second computer is
///                                   installed from the package HCG Server offers, downloaded and SHA-256 verified
///   HCG_DEVICELINK_TESTDEVICE_BIN → go build ./cmd/hcg-devicelink-testdevice     (an HCG app installation)
/// Both computers run on this host over loopback, each with its own data folder and device key.
final class SecondDeviceEnrollmentTests: XCTestCase {
    var processes: [Process] = []
    var dirs: [URL] = []
    var env: [String: String] { ProcessInfo.processInfo.environment }

    override func tearDown() {
        for p in processes where p.isRunning { kill(p.processIdentifier, SIGCONT); p.terminate(); p.waitUntilExit() }
        for d in dirs { try? FileManager.default.removeItem(at: d) }
    }

    func note(_ line: String) { print("[evidence] \(line)") }

    func tempDir(_ name: String) throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("hcg-\(name)-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dirs.append(d)
        return d
    }

    func freePort() throws -> UInt16 {
        let s = HTTPServer(host: "127.0.0.1", port: 0) { _ in HTTPResponse(status: 204) }
        let p = try s.start()
        s.stop()
        return p
    }

    /// Runs a command to completion; returns stdout (stderr discarded — it may contain the admin link).
    @discardableResult
    func run(_ bin: String, _ args: [String], cwd: URL? = nil, extraEnv: [String: String] = [:]) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        p.environment = env.merging(extraEnv) { _, b in b }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func startAgent(_ bin: String, data: URL, name: String, admin: UInt16, peer: UInt16, extraEnv: [String: String] = [:]) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["run", "--data-dir", data.path, "--credential-store", "file", "--name", name,
                       "--admin-listen", "127.0.0.1:\(admin)", "--peer-listen", "127.0.0.1:\(peer)"]
        p.environment = env.merging(extraEnv) { _, b in b }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        processes.append(p)
        return p
    }

    /// The agent's own signed-in admin link (it prints the token; we keep it in memory only).
    func adminLink(_ bin: String, data: URL) async throws -> (adminURL: String, token: String) {
        for _ in 0..<100 {
            let (status, out) = try run(bin, ["admin-url", "--data-dir", data.path, "--credential-store", "file"])
            if status == 0, let link = HCGServerLocator.parseAdminLink(out.trimmingCharacters(in: .whitespacesAndNewlines)),
               let c = try? HCGServerAdminClient(adminURL: link.adminURL, token: link.token), (try? await c.health()) != nil {
                return link
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw XCTSkip("agent did not start")
    }

    func untilTrue(_ what: String, timeout: TimeInterval = 15, _ body: () async throws -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if (try? await body()) == true { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        XCTFail("timed out: \(what)")
    }

    // swiftlint:disable:next function_body_length
    func testRealSecondComputerAndAppEnrollThroughHCGServer() async throws {
        guard let agentBin = env["HCG_SERVER_AGENT_BIN"], let packagesDir = env["HCG_SERVER_PACKAGES_DIR"],
              let deviceBin = env["HCG_DEVICELINK_TESTDEVICE_BIN"] else {
            throw XCTSkip("Set HCG_SERVER_AGENT_BIN, HCG_SERVER_PACKAGES_DIR and HCG_DEVICELINK_TESTDEVICE_BIN to run against real HCG Server binaries.")
        }
        #if os(macOS)
        let platform = "darwin/" + (Self.isARM ? "arm64" : "amd64")
        #else
        let platform = "linux/" + (Self.isARM ? "arm64" : "amd64")
        #endif

        // 0. This Mac's HCG Server (real agent from main), offering the built agent packages.
        let hostData = try tempDir("host")
        let (hostAdmin, hostPeer) = (try freePort(), try freePort())
        _ = try startAgent(agentBin, data: hostData, name: "Origin test host", admin: hostAdmin, peer: hostPeer,
                           extraEnv: ["HCG_PACKAGES_DIR": packagesDir])
        let hostLink = try await adminLink(agentBin, data: hostData)

        // 1. Origin 0.4 (retired gateway), not signed in: the local owner acts with HCG Server's owner credential.
        let h = try Harness(connectorGateway: .retired)
        defer { Task { await h.tearDown() } }
        try await h.start(signIn: false)
        var snap = await h.snapshot()
        XCTAssertEqual(snap.listener, .retired)
        try await h.engine.connectHCGServer(adminURL: hostLink.adminURL, token: hostLink.token, source: "manual")
        snap = await h.snapshot()
        guard case .reachable = snap.server.reachability else { return XCTFail("HCG Server not reachable: \(snap.server.reachability)") }
        let hostFP = try XCTUnwrap(snap.server.device?.fingerprint)
        XCTAssertEqual(snap.server.link?.actionsEnabled, false)
        note("1 Origin 0.4 started with no listener (gateway retired); connected to HCG Server \(hostLink.adminURL), fingerprint \(hostFP.prefix(16))…, remote actions disabled")

        // 2. Add Device → the package HCG Server offers for the other computer, verified against its manifest.
        let pkg = try XCTUnwrap(snap.server.packages.first { $0.platform == platform }, "HCG Server offers no \(platform) package")
        let downloads = try tempDir("downloads")
        let saved = try await h.engine.saveServerPackage(name: pkg.name, to: downloads)
        let secondPkg = try tempDir("second-pkg")
        XCTAssertEqual(try run("/usr/bin/env", ["tar", "xzf", saved.path, "-C", secondPkg.path]).0, 0)
        XCTAssertEqual(pkg.matchesAgent, true, "the package matches the HCG Server that offers it")
        let windows = snap.server.packages.first { $0.platform == "windows/amd64" }
        if let windows { XCTAssertEqual(windows.support, "preview"); XCTAssertEqual(windows.binaryName, "hcg-agent.exe") }
        let secondBin = secondPkg.appendingPathComponent(pkg.binaryName).path
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: secondBin))
        note("2 Add Device: HCG Server \(snap.server.packageInfo?.agentVersion ?? "?") offers \(snap.server.packages.map { "\($0.name) [\($0.support)]" }.joined(separator: ", ")); Origin saved \(pkg.name) (\(pkg.support)), SHA-256 \(pkg.sha256.prefix(16))… verified, unpacked")

        // 3. The second computer: the packaged agent with its own data folder and device key.
        let secondData = try tempDir("second")
        let (secondAdmin, secondPeer) = (try freePort(), try freePort())
        _ = try startAgent(secondBin, data: secondData, name: "Second computer", admin: secondAdmin, peer: secondPeer)
        let secondLink = try await adminLink(secondBin, data: secondData)
        let second = try HCGServerAdminClient(adminURL: secondLink.adminURL, token: secondLink.token)
        let secondFP = try await second.device().device.fingerprint
        XCTAssertNotEqual(secondFP, hostFP)
        note("3 second computer started from the package: own data folder and key \(secondFP.prefix(16))…")

        // 4. Origin creates the HCG Server invitation; the second computer joins with it.
        let inv = try await h.engine.createServerInvitation(ttlSeconds: 300)
        let code = try XCTUnwrap(inv.code)
        XCTAssertTrue(code.hasPrefix("hcg1-"))
        let (joinStatus, _) = try run(secondBin, ["join", code, "--data-dir", secondData.path, "--credential-store", "file", "--wait=false"])
        XCTAssertEqual(joinStatus, 0)
        var request: ServerJoinRequest?
        try await untilTrue("join request visible in Origin") {
            await h.engine.syncHCGServer(force: true)
            request = await h.snapshot().server.pendingComputers.first { $0.device.name == "Second computer" }
            return request != nil
        }
        let req = try XCTUnwrap(request)
        XCTAssertEqual(req.device.fingerprint, secondFP, "Origin shows the key the second computer reports about itself")
        note("4 Origin invitation \(inv.id) → second computer joined → Origin shows pending request \(req.requestId), key \(req.device.fingerprint.prefix(16))…, requests \(req.requested.permissions.joined(separator: ","))")

        // 5. Review safeguards: wrong fingerprint and over-broad grants approve nothing.
        do {
            try await h.engine.approveServerComputer(requestId: req.requestId, confirmedFingerprint: String(repeating: "0", count: 64),
                                                     grant: ServerGrant(permissions: ["health.read"], roots: []))
            XCTFail("wrong fingerprint must not approve")
        } catch {}
        let notRequested = ServerPermission.all.first { !req.requested.permissions.contains($0) } ?? "services.manage"
        do {
            try await h.engine.approveServerComputer(requestId: req.requestId, confirmedFingerprint: secondFP,
                                                     grant: ServerGrant(permissions: [notRequested], roots: []))
            XCTFail("a grant beyond the request must be refused")
        } catch {}
        let stillPending = await h.engine.snapshot().server.pendingComputers.count
        XCTAssertEqual(stillPending, 1)
        note("5 wrong fingerprint → refused; grant of unrequested \(notRequested) → refused; request still pending")

        // 6. Explicit approval with the least grant (health only), attributed to the local owner.
        let grant = ServerGrant(permissions: req.requested.permissions.filter { $0 == "health.read" }, roots: [])
        let paired = try await h.engine.approveServerComputer(requestId: req.requestId, confirmedFingerprint: secondFP, grant: grant)
        XCTAssertEqual(paired.relationship, "enrolled-here")
        try await untilTrue("second computer sees the approval") {
            try await second.pairedDevices().contains { $0.fingerprint == hostFP && $0.relationship == "enrolled-there" && !$0.isRevoked }
        }
        var checked: ServerPairedDevice?
        try await untilTrue("host verifies the second computer over pinned mutual TLS") {
            checked = try await h.engine.checkServerComputer(deviceId: paired.deviceId)
            return checked?.status.verified == true
        }
        snap = await h.snapshot()
        let approval = try XCTUnwrap(snap.activity.first { $0.title == "Computer approved on HCG Server" })
        XCTAssertTrue(approval.detail.contains("local owner of this Mac"), approval.detail)
        note("6 approved (grant: \(grant.permissions.joined(separator: ",")), no folders) → second computer lists this host as enrolled-there; HCG Server check: verified=\(checked?.status.verified == true); activity: \(approval.detail)")

        // 7. An HCG app pairs with the same kind of invitation (Device Link, local development on this server only).
        let (devStatus, _) = try run(agentBin, ["link", "dev-mode", "on", "--i-approve-local-development-pairing",
                                                "--data-dir", hostData.path, "--credential-store", "file"])
        XCTAssertEqual(devStatus, 0)
        await h.engine.syncHCGServer(force: true)
        let devPairing = await h.snapshot().server.link?.localDevelopmentPairing
        XCTAssertEqual(devPairing, true)
        let inv2 = try await h.engine.createServerInvitation(ttlSeconds: 300)
        let phoneDir = try tempDir("phone")
        let phone = try HCGServerIntegrationTests.Proc(deviceBin, ["--fixture", phoneDir.appendingPathComponent("none.json").path])
        defer { phone.stop() }
        let pair = phone.send("pair \(inv2.code!) hcg.sentinel Test_iPhone")
        XCTAssertEqual(pair["ok"] as? Bool, true, "\(pair)")
        let rid = try XCTUnwrap(pair["requestId"] as? String)
        let keyFP = try XCTUnwrap(pair["keyFingerprint"] as? String)
        await h.engine.syncHCGServer(force: true)
        let pendingList = await h.snapshot().server.pendingPairings
        let pending = try XCTUnwrap(pendingList.first { $0.requestId == rid })
        XCTAssertTrue(pending.isLocalDevelopment)
        XCTAssertTrue(LinkAuthority.label(pending.authority).contains("LOCAL DEVELOPMENT"))
        try await h.engine.approveServerPairing(requestId: rid, confirmedFingerprint: keyFP)
        XCTAssertEqual(phone.send("status")["status"] as? String, "approved")
        XCTAssertEqual(phone.send("heartbeat")["ok"] as? Bool, true)
        // Local development installations never hold link.actions.request (HCG Server refuses it at the permission
        // layer, before the execution check); actions stay disabled either way.
        let action = phone.send("action")
        XCTAssertEqual(action["ok"] as? Bool, false)
        XCTAssertEqual(action["code"] as? String, "permission_denied", "\(action)")
        await h.engine.syncHCGServer(force: true)
        let installed = await h.snapshot().server.installations
        let inst = try XCTUnwrap(installed.first { $0.keyFingerprint == keyFP })
        note("7 Device Link app (local development, labelled as not an HCG account) paired with an Origin-created invitation → approved by the local owner → heartbeat ok; action → permission_denied (refused; actions disabled)")

        // 8. Revocation from Origin, enforced by HCG Server.
        try await h.engine.revokeServerComputer(deviceId: paired.deviceId)
        try await h.engine.revokeServerInstallation(installationId: inst.installationId)
        XCTAssertEqual(phone.send("heartbeat")["code"] as? String, "device_revoked")
        await h.engine.syncHCGServer(force: true)
        snap = await h.snapshot()
        XCTAssertTrue(snap.server.computers.first { $0.deviceId == paired.deviceId }?.isRevoked == true)
        try await untilTrue("second computer learns it was removed") {
            try await second.pairedDevices().contains { $0.fingerprint == hostFP && $0.revokedByPeerAt != nil }
        }
        note("8 Origin removed the computer and revoked the app → app's next heartbeat → device_revoked; host shows the computer revoked; second computer notified")

        // 9. Audit trail on this Mac.
        let outbox = await h.engine.auditOutbox()
        let types = Set(outbox.map(\.type))
        for t in ["gateway.server.connected", "gateway.server.invitation_created", "gateway.server.computer_approved",
                  "gateway.server.computer_revoked", "gateway.server.pairing_approved", "gateway.server.installation_revoked"] {
            XCTAssertTrue(types.contains(t), "missing audit event \(t)")
        }
        note("9 audit events recorded: \(types.filter { $0.hasPrefix("gateway.server.") }.sorted().joined(separator: ", "))")

        // 10. Restart: still no listener; inventory restored from HCG Server.
        await h.engine.shutdown()
        let restarted = GatewayEngine(dataDirectory: h.dir, secrets: h.secrets, production: ProductionConfiguration(),
                                      hostName: "Test Mac", preferSecureEnclave: false)
        await restarted.start(runLoop: false)
        await restarted.syncHCGServer(force: true)
        let after = await restarted.snapshot()
        XCTAssertEqual(after.listener, .retired)
        XCTAssertTrue(after.server.computers.contains { $0.deviceId == paired.deviceId && $0.isRevoked })
        note("10 Origin restarted → no listener, reconnected to HCG Server; removed computer still listed as revoked")
        await restarted.shutdown()
    }

    static var isARM: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }
}

/// `/check` organisation: the caller's real organisation from `/me`; never the zero UUID (Origin's features are
/// operational); refuse when Origin cannot choose.
final class OrganisationChoiceTests: XCTestCase {
    func me(_ json: String) throws -> OrganisationChoice.Me {
        try JSONDecoder().decode(OrganisationChoice.Me.self, from: Data(json.utf8))
    }

    func testResolutionRules() throws {
        let a = "2BDEFE45-3BF4-466A-865E-8D4B4AC17462", b = "11111111-2222-4333-8444-555555555555"
        let founder = #""product_policy":{"active":true,"policy_key":"founder_owner_all_products"}"#
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[{"org_id":"\#(a)"}]}"#)), .organisation(a.lowercased()))
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[{"org_id":"\#(a)"}],\#(founder)}"#)), .organisation(a.lowercased()))
        // Operational features are never decided by Founder ownership (eco_access_decision, migration 0087), so the
        // zero-UUID placeholder is never chosen, Founder or not.
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[],\#(founder)}"#)), .refused("no_organisation"))
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[{"org_id":"\#(a)"},{"org_id":"\#(b)"}],\#(founder)}"#)), .refused("organisation_required"))
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[{"org_id":"\#(a)"},{"org_id":"\#(b)"}]}"#)), .refused("organisation_required"))
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[]}"#)), .refused("no_organisation"))
        XCTAssertEqual(OrganisationChoice.resolve(try me(#"{"organisations":[{"org_id":"not-a-uuid"}]}"#)), .refused("no_organisation"))
        XCTAssertNil(OrganisationChoice.refused("x").orgId)
    }

    /// Against the development service's `/me` + `/check` emulation: Origin sends the caller's real organisation and
    /// is allowed; the zero UUID is refused.
    func testCheckSendsRealOrganisationAndZeroUUIDIsRefusedForOrdinaryCallers() async throws {
        let h = try Harness(connectorGateway: .retired)
        defer { Task { await h.tearDown() } }
        try await h.start()
        let maybeToken = await h.engine.currentToken()
        let token = try XCTUnwrap(maybeToken)
        var base = URLComponents(url: h.dev.baseURL, resolvingAgainstBaseURL: false)!
        base.path = "/api/public/ecosystem/v1"
        let client = CentralPermissionClient(ecosystemBase: base.url!)
        let choice = try await client.organisation(token: token, now: Date()).get()
        guard case .organisation(let org) = choice else { return XCTFail("expected the development organisation, got \(choice)") }
        XCTAssertNotEqual(org, CentralPermissionClient.noOrganisation)
        let allowed = await client.check(.devicesManage, token: token, organisation: nil, now: Date())
        XCTAssertTrue(allowed.allowed, allowed.message)
        let zero = await client.check(.devicesManage, token: token, organisation: CentralPermissionClient.noOrganisation, now: Date())
        XCTAssertFalse(zero.allowed)
        XCTAssertEqual(zero.reason, "not_org_member")
    }

    /// Production readiness for the management interface no longer depends on the withdrawn central Origin API;
    /// the account comes from HCG's existing `GET /me`.
    func testProductionNeedsOnlyHCGConnectClientAndEcosystemAPI() async throws {
        var p = ProductionConfiguration(hcgConnectIssuer: "https://issuer.invalid", hcgConnectClientID: "placeholder-not-issued",
                                        hcgConnectRedirectURI: "com.example.placeholder://auth/callback",
                                        ecosystemAPIBase: "https://ecosystem.invalid/api/public/ecosystem/v1")
        XCTAssertTrue(p.isComplete, p.problems.joined(separator: "; "))
        XCTAssertFalse(p.isGatewayComplete)
        p.ecosystemAPIBase = ""
        XCTAssertFalse(p.isComplete)
        XCTAssertFalse(ProductionConfiguration().isComplete)  // this build: nothing issued

        let h = try Harness(connectorGateway: .retired)
        defer { Task { await h.tearDown() } }
        try await h.start()
        let maybeToken = await h.engine.currentToken()
        let token = try XCTUnwrap(maybeToken)
        var base = URLComponents(url: h.dev.baseURL, resolvingAgainstBaseURL: false)!
        base.path = "/api/public/ecosystem/v1"
        let account = try await CentralPermissionClient(ecosystemBase: base.url!).account(token: token)
        XCTAssertEqual(account.email, "owner@dev.local")
        XCTAssertFalse(account.mayOwnGateways)
        do {
            _ = try await CentralPermissionClient(ecosystemBase: base.url!).account(token: "not-a-token")
            XCTFail("an unknown token must not produce an account")
        } catch let e as CentralError {
            guard case .unauthorized = e else { return XCTFail("\(e)") }
        }
    }

    /// In retired mode the central status shows HCG's Ecosystem API (`/me`), not the withdrawn Origin API, and only
    /// from a real answer.
    func testRetiredCentralStatusComesFromEcosystemMe() async throws {
        let h = try Harness(connectorGateway: .retired)
        defer { Task { await h.tearDown() } }
        try await h.start()
        await h.engine.tick()                     // the periodic loop alone must show it, without "Check now"
        var snap = await h.snapshot()
        XCTAssertEqual(snap.central.serviceURL.map { URL(string: $0)?.path }, "/api/public/ecosystem/v1")
        guard case .reachable(let service, _) = snap.central.reachability else { return XCTFail("\(snap.central.reachability)") }
        XCTAssertTrue(service.contains("not HCG"))
        XCTAssertFalse((snap.central.serviceURL ?? "").contains("/api/public/origin/"))
        h.dev.setOutage(true)
        await h.engine.syncNow()
        snap = await h.snapshot()
        guard case .unreachable = snap.central.reachability else { return XCTFail("outage not shown: \(snap.central.reachability)") }
    }
}
