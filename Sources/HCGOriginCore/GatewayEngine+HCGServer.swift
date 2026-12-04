import Foundation
import HCGOriginProtocol

extension GatewayEngine {
    static let serverTokenName = "hcg-server-admin-token"

    func serverClient() -> HCGServerAdminClient? {
        guard let conn = settings.hcgServer,
              let data = try? secrets.read(Self.serverTokenName), let token = String(data: data, encoding: .utf8) else { return nil }
        return try? HCGServerAdminClient(adminURL: conn.adminURL, token: token)
    }

    /// Connects Origin to HCG Server's owner API (loopback). Verifies the connection with a real request before
    /// storing anything; the owner token is kept only in Origin's secret store (Keychain on macOS).
    public func connectHCGServer(adminURL: String, token: String, source: String) async throws {
        let by = try await authorizeOwnerAction(.appAccess)
        let client = try HCGServerAdminClient(adminURL: adminURL, token: token)
        let device = try await client.device()
        let link = try await client.linkStatus()
        try secrets.write(Self.serverTokenName, Data(token.utf8))
        updateSettings { $0.hcgServer = HCGServerConnection(adminURL: client.baseURL.absoluteString, source: source) }
        serverState.connection = settings.hcgServer
        serverState.device = device.device
        serverState.link = link
        log(.gateway, .success, "Connected to HCG Server",
            "\(device.device.name) (\(device.device.platform ?? "?"), agent \(device.device.agentVersion ?? "?"), key \(KeyFingerprint.short(device.device.fingerprint))) at \(client.baseURL.absoluteString) — by \(by). Device Link \(link.configured == true ? "configured" : "not configured").")
        queueEvent("gateway.server.connected", detail: "HCG Server \(device.device.deviceId) by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
    }

    /// Connects to the HCG Server agent on this Mac using its runtime file and its Keychain token (macOS asks first).
    public func connectLocalHCGServer() async throws {
        guard let rt = HCGServerLocator.runtime() else {
            throw HCGServerError.notFound("HCG Server is not running on this Mac (no runtime.json in \(HCGServerLocator.defaultDataDirectory().path)). Start HCG Server, or paste its admin link.")
        }
        #if os(macOS)
        let token = try HCGServerLocator.keychainToken()
        try await connectHCGServer(adminURL: "http://\(rt.adminAddress)", token: token, source: "runtime.json")
        #else
        throw HCGServerError.notFound("Reading HCG Server's token from the Keychain is available on macOS only; paste the admin link instead.")
        #endif
    }

    public func disconnectHCGServer() {
        try? secrets.delete(Self.serverTokenName)
        updateSettings { $0.hcgServer = nil }
        serverState = .empty
        log(.gateway, .info, "Disconnected from HCG Server", "The owner token was removed from Origin's secret store by \(attribution()). HCG Server itself is unchanged.")
        queueEvent("gateway.server.disconnected", detail: "by \(attributedId)")
        persist()
        notify()
    }

    public func syncHCGServer(force: Bool = false) async {
        guard settings.hcgServer != nil else {
            if serverState.connection != nil { serverState = .empty }
            return
        }
        let now = clock()
        if serverSyncing { return }
        if !force, let last = lastServerSync, now.timeIntervalSince(last) < TimeInterval(max(2, settings.centralSyncSeconds)) { return }
        serverSyncing = true
        lastServerSync = now
        defer { serverSyncing = false }
        serverState.connection = settings.hcgServer
        guard let client = serverClient() else {
            serverState.reachability = .unauthorized
            serverState.lastError = "No owner token for HCG Server. Reconnect in Settings."
            return
        }
        do {
            let health = try await client.health()
            let device = try await client.device()
            let link = try await client.linkStatus()
            let pairings = try await client.pairings()
            let installations = try await client.installations()
            let joins = try await client.joinRequests()
            let computers = try await client.pairedDevices()
            let wasReachable: Bool = { if case .reachable = serverState.reachability { return true }; return false }()
            if !wasReachable && serverState.lastSyncAt != nil {
                log(.connection, .success, "HCG Server reachable again", "\(device.device.name) at \(client.baseURL.absoluteString).")
            }
            noteServerChanges(old: serverState, newPairings: pairings, newInstallations: installations)
            noteComputerChanges(old: serverState, newRequests: joins, newComputers: computers)
            serverState.health = health
            serverState.device = device.device
            serverState.link = link
            serverState.pairings = pairings.sorted { $0.receivedAt > $1.receivedAt }
            serverState.installations = installations.sorted { $0.pairedAt > $1.pairedAt }
            serverState.computerRequests = joins.sorted { $0.receivedAt > $1.receivedAt }
            serverState.computers = computers.sorted { $0.pairedAt > $1.pairedAt }
            if let pk = try? await client.packages() { serverState.packages = pk.packages; serverState.packageInfo = pk }
            serverState.reachability = .reachable(at: clock())
            serverState.lastSyncAt = clock()
            serverState.lastError = nil
        } catch let e as HCGServerError {
            serverState.lastError = e.description
            if case .unauthorized = e {
                serverState.reachability = .unauthorized
            } else if case .unreachable(_, let since) = serverState.reachability {
                serverState.reachability = .unreachable(e.description, since: since)
            } else {
                serverState.reachability = .unreachable(e.description, since: clock())
                log(.connection, .error, "HCG Server unreachable", e.description + " Origin keeps retrying.")
                queueEvent("gateway.server.unreachable", detail: e.description)
            }
        } catch {
            serverState.lastError = "\(error)"
        }
    }

    /// Activity for changes HCG Server reports (new requests, presence), so the log shows what happened when.
    func noteServerChanges(old: HCGServerSnapshot, newPairings: [LinkPairingInfo], newInstallations: [LinkInstallationInfo]) {
        guard old.lastSyncAt != nil else { return } // first sync: no change history yet
        let known = Set(old.pairings.map(\.requestId))
        for p in newPairings where !known.contains(p.requestId) && p.status == "pending" {
            log(.enrollment, .info, "Device Link pairing request received",
                "\(p.installation.name) (\(p.installation.app) \(p.installation.appVersion), \(p.installation.platform)) for \(Self.accountLabel(p.account, authority: p.authority)), key \(KeyFingerprint.short(p.keyFingerprint)). "
                + (p.isLocalDevelopment
                   ? "LOCAL DEVELOPMENT pairing: HCG Server verified the device signature only; no HCG account or ERP permission is involved. Waiting for your review."
                   : "HCG Server verified the signature, HCG Connect token and ERP permission; waiting for your review."))
        }
        let before = Dictionary(old.installations.map { ($0.installationId, $0.state) }, uniquingKeysWith: { a, _ in a })
        for i in newInstallations {
            guard let prev = before[i.installationId], prev != i.state else { continue }
            switch i.state {
            case "online": log(.connection, .success, "Device Link device online", "\(i.name) (\(i.app)).")
            case "offline": log(.connection, .warning, "Device Link device offline", "\(i.name) (\(i.app)): no contact within HCG Server's presence window.")
            case "revoked": log(.revocation, .warning, "Device Link device revoked", "\(i.name) (\(i.app)) by \(i.revokedBy ?? "?").")
            default: break
            }
        }
    }

    static func accountLabel(_ a: LinkAccountInfo, authority: String?) -> String {
        if authority == LinkAuthority.localDevelopment { return LinkAuthority.label(authority) }
        return a.email ?? a.subject
    }

    /// Activity for computer (agent) join requests and paired computers reported by HCG Server.
    func noteComputerChanges(old: HCGServerSnapshot, newRequests: [ServerJoinRequest], newComputers: [ServerPairedDevice]) {
        guard old.lastSyncAt != nil else { return }
        let known = Set(old.computerRequests.map(\.requestId))
        for r in newRequests where !known.contains(r.requestId) && r.status == "pending" {
            log(.enrollment, .info, "Computer join request received",
                "\(r.device.name) (\(r.device.platform ?? "?"), agent \(r.device.agentVersion ?? "?")) from \(r.observedFrom ?? r.peerAddress ?? "?"), key \(KeyFingerprint.short(r.device.fingerprint)); requests \(r.requested.permissions.joined(separator: ", ")). Waiting for your review.",
                requestId: r.requestId)
        }
        let before = Dictionary(old.computers.map { ($0.deviceId, $0.isRevoked) }, uniquingKeysWith: { a, _ in a })
        for c in newComputers where before[c.deviceId] == false && c.isRevoked {
            log(.revocation, .warning, "Computer removed on HCG Server", "\(c.name) is no longer trusted by HCG Server.", deviceId: c.deviceId)
        }
    }

    /// Creates a single-use HCG Server pairing invitation (`hcg1-…`). The same code enrolls a computer
    /// (`hcg-agent join`) or an HCG app (Device Link). Origin never issues invitations of its own.
    public func createServerInvitation(ttlSeconds: Int = 600) async throws -> HCGServerInvitation {
        let by = try await authorizeOwnerAction(.devicesManage)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let inv = try await client.createInvitation(ttlSeconds: ttlSeconds)
        serverState.lastInvitation = inv
        log(.pairing, .info, "HCG Server invitation created", "\(inv.id), valid until \(Self.timeFormatter.string(from: inv.expiresAt)), by \(by). Single use; for one computer or one HCG app.")
        queueEvent("gateway.server.invitation_created", detail: "\(inv.id) by \(attributedId)")
        persist()
        notify()
        return inv
    }

    /// Saves one of HCG Server's agent packages (SHA-256 verified against HCG Server's manifest) into `directory`,
    /// for the owner to copy to the other computer. Nothing is installed or run.
    @discardableResult
    public func saveServerPackage(name: String, to directory: URL) async throws -> URL {
        _ = try await authorizeOwnerAction(.appAccess)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let list = try await client.packages().packages
        guard let p = list.first(where: { $0.name == name }) else { throw HCGServerError.notFound("HCG Server does not offer \(name).") }
        let data = try await client.downloadPackage(p)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let out = directory.appendingPathComponent(p.name)
        try data.write(to: out, options: .atomic)
        log(.pairing, .info, "Agent package saved", "\(p.name) (\(p.platform), \(p.support)) — SHA-256 \(p.sha256.prefix(16))… verified — saved to \(out.path).")
        notify()
        return out
    }

    // MARK: Device Link apps

    /// Approves a Device Link pairing on HCG Server after the owner compared the key fingerprint with the device.
    public func approveServerPairing(requestId: String, confirmedFingerprint: String) async throws {
        let by = try await authorizeOwnerAction(.devicesManage)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let pairings = try await client.pairings()
        guard let p = pairings.first(where: { $0.requestId == requestId }) else { throw HCGServerError.notFound("No such pairing request on HCG Server.") }
        guard p.status == "pending" else { throw HCGServerError.notFound("The request is \(p.status); only pending requests can be approved.") }
        guard Self.sameFingerprint(p.keyFingerprint, confirmedFingerprint) else {
            log(.security, .warning, "Approval refused: fingerprint not confirmed", "\(p.installation.name): the confirmed fingerprint does not match the request.")
            throw HCGServerError.notFound("The confirmed key fingerprint does not match this request. Nothing was approved.")
        }
        let inst = try await client.approve(requestId: requestId)
        log(.decision, .success, "Device Link pairing approved",
            "\(inst.name) (\(inst.app) \(inst.appVersion)) for \(Self.accountLabel(p.account, authority: p.authority)), key \(KeyFingerprint.short(p.keyFingerprint)) — approved by \(by). Remote actions stay disabled.",
            deviceId: inst.installationId, requestId: requestId)
        queueEvent("gateway.server.pairing_approved", deviceId: inst.installationId, requestId: requestId,
                   detail: "\(inst.app) for \(p.isLocalDevelopment ? "local-development" : p.account.subject) approved by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
        notify()
    }

    public func rejectServerPairing(requestId: String) async throws {
        let by = try await authorizeOwnerAction(.devicesManage, reduction: true)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        try await client.reject(requestId: requestId)
        log(.decision, .warning, "Device Link pairing rejected", "Request \(requestId) rejected by \(by).", requestId: requestId)
        queueEvent("gateway.server.pairing_rejected", requestId: requestId, detail: "rejected by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
        notify()
    }

    public func revokeServerInstallation(installationId: String) async throws {
        let by = try await authorizeOwnerAction(.devicesManage, reduction: true)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let name = serverState.installations.first { $0.installationId == installationId }?.name ?? installationId
        try await client.revoke(installationId: installationId)
        log(.revocation, .warning, "Device Link device revoked", "\(name) revoked on HCG Server by \(by). Its next request is refused (device_revoked).",
            deviceId: installationId)
        queueEvent("gateway.server.installation_revoked", deviceId: installationId, detail: "revoked by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
        notify()
    }

    // MARK: Computers (HCG Server agents joining this one)

    /// Approves a computer's join request on HCG Server with `grant` (a subset of what it requested) after the owner
    /// compared the key fingerprint with the joining computer. Nothing in a grant can execute commands.
    @discardableResult
    public func approveServerComputer(requestId: String, confirmedFingerprint: String, grant: ServerGrant) async throws -> ServerPairedDevice {
        let by = try await authorizeOwnerAction(.devicesManage)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let reqs = try await client.joinRequests()
        guard let r = reqs.first(where: { $0.requestId == requestId }) else { throw HCGServerError.notFound("No such join request on HCG Server.") }
        guard r.status == "pending" else { throw HCGServerError.notFound("The request is \(r.status); only pending requests can be approved.") }
        guard Self.sameFingerprint(r.device.fingerprint, confirmedFingerprint) else {
            log(.security, .warning, "Approval refused: fingerprint not confirmed", "\(r.device.name): the confirmed fingerprint does not match the request.")
            throw HCGServerError.notFound("The confirmed key fingerprint does not match this request. Nothing was approved.")
        }
        let extra = grant.permissions.filter { !r.requested.permissions.contains($0) }
        guard extra.isEmpty else {
            throw HCGServerError.notFound("The computer did not request \(extra.joined(separator: ", ")). A grant can only narrow what was requested.")
        }
        let d = try await client.approveJoin(requestId: requestId, grant: grant)
        let perms = grant.permissions.isEmpty ? "no permissions" : grant.permissions.joined(separator: ", ")
        log(.decision, .success, "Computer approved on HCG Server",
            "\(d.name) (\(d.platform ?? "?"), key \(KeyFingerprint.short(d.fingerprint))) granted \(perms) — approved by \(by). No command execution exists in this grant.",
            deviceId: d.deviceId, requestId: requestId)
        queueEvent("gateway.server.computer_approved", deviceId: d.deviceId, requestId: requestId, detail: "\(perms) approved by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
        notify()
        return d
    }

    public func rejectServerComputer(requestId: String) async throws {
        let by = try await authorizeOwnerAction(.devicesManage, reduction: true)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        try await client.rejectJoin(requestId: requestId)
        log(.decision, .warning, "Computer join rejected", "Request \(requestId) rejected by \(by).", requestId: requestId)
        queueEvent("gateway.server.computer_rejected", requestId: requestId, detail: "rejected by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
        notify()
    }

    /// Removes (revokes) a paired computer on HCG Server; its requests are refused from then on.
    public func revokeServerComputer(deviceId: String) async throws {
        let by = try await authorizeOwnerAction(.devicesManage, reduction: true)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let name = serverState.computers.first { $0.deviceId == deviceId }?.name ?? deviceId
        try await client.removeDevice(deviceId: deviceId)
        log(.revocation, .warning, "Computer removed on HCG Server", "\(name) removed by \(by). HCG Server refuses its requests from now on.", deviceId: deviceId)
        queueEvent("gateway.server.computer_revoked", deviceId: deviceId, detail: "removed by \(attributedId)")
        persist()
        await syncHCGServer(force: true)
        notify()
    }

    /// Asks HCG Server to verify a paired computer now (pinned key, reachability). Read-only.
    @discardableResult
    public func checkServerComputer(deviceId: String) async throws -> ServerPairedDevice {
        _ = try await authorizeOwnerAction(.appAccess)
        guard let client = serverClient() else { throw HCGServerError.notFound("Connect HCG Server first.") }
        let d = try await client.checkDevice(deviceId: deviceId)
        log(.connection, d.status.verified ? .success : .warning, "Computer checked",
            "\(d.name): \(d.status.verified ? "verified (pinned key answered)" : (d.status.detail ?? "not verified")).", deviceId: deviceId)
        await syncHCGServer(force: true)
        notify()
        return d
    }

    static func sameFingerprint(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isHexDigit } }
        let x = norm(a), y = norm(b)
        return !x.isEmpty && x == y
    }
}
