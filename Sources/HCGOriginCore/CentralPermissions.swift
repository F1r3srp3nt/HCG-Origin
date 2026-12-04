import Foundation
import HCGOriginProtocol
import HCGHTTP

/// HCG Origin's centrally governed features (PROPOSED keys for product `hcg.origin`, contract revision 4; see
/// docs/CENTRAL-HANDOFF.md). ERP App Access decides; Origin only asks. They govern what a person may do *in Origin*.
/// What a device may do is governed by HCG Server's Device Link permissions (`hcg.server` / `devicelink.*`).
public enum OriginFeature: String, CaseIterable, Sendable, Codable {
    case appAccess = "origin.app.access"
    case devicesManage = "origin.devices.manage"
    case auditRead = "origin.audit.read"
    case actionsApprove = "origin.actions.approve"

    public static let productId = "hcg.origin"

    /// Execution-related features are disabled in this build, whatever central says.
    public var isExecutionRelated: Bool { self == .actionsApprove }

    public var title: String {
        switch self {
        case .appAccess: return "Application access"
        case .devicesManage: return "Device management (invite, approve, reject, revoke)"
        case .auditRead: return "Audit log access"
        case .actionsApprove: return "Remote action approval"
        }
    }
}

/// Command execution is not part of this milestone. No setting, licence, role (including Founder) or
/// central answer can turn it on: there is no code path that executes anything.
public enum ExecutionPolicy {
    public static let enabledInThisBuild = false
    public static let reason = "Remote actions and command execution are disabled in this build of HCG Origin. They need a separate review, a registered action type and explicit approval on the target device."
}

public struct PermissionDecision: Equatable, Sendable {
    public var feature: OriginFeature
    public var allowed: Bool
    /// Central `reason` or a local reason (e.g. execution_disabled, not_signed_in, central_unavailable).
    public var reason: String
    public var layer: String?
    public var at: Date
    public var source: String // "central" | "local"

    public var message: String {
        if allowed { return "\(feature.title): allowed" }
        switch reason {
        case "execution_disabled": return ExecutionPolicy.reason
        case "not_signed_in": return "Sign in to check “\(feature.title)” with HCG."
        case "not_configured": return "Central permission checks are not configured for this environment; “\(feature.title)” is refused."
        case "central_unavailable": return "HCG could not be asked about “\(feature.title)”, so it is refused (fail closed)."
        case "session_ended": return "Your HCG session is no longer accepted; sign in again."
        case "feature_unavailable": return "“\(feature.title)” (\(feature.rawValue)) is not registered or not enabled for HCG Origin."
        case "user_not_permitted": return "Your account has no grant for “\(feature.title)” (\(feature.rawValue))."
        case "organisation_required": return "Your HCG account belongs to several organisations and Origin cannot choose one, so “\(feature.title)” is refused. (Organisation selection is listed in docs/CENTRAL-HANDOFF.md.)"
        case "no_organisation": return "Your HCG account has no organisation, so “\(feature.title)” cannot be checked and is refused."
        default: return "“\(feature.title)” refused by HCG: \(reason)."
        }
    }
}

public struct PermissionFailure: Error, Equatable, Sendable {
    public var reason: String
    public var layer: String?
}

public enum PermissionError: Error, CustomStringConvertible, Equatable {
    case denied(PermissionDecision)
    public var description: String {
        switch self { case .denied(let d): return d.message }
    }
}

/// The organisation Origin sends as `org_id` to `/check`, chosen from `GET {base}/me` per HCG's shared product
/// access contract (docs/hcg-connect/shared-product-access-handoff.md on the main site):
/// * exactly one organisation → that organisation (also for the Founder: "apps with an organisation context should
///   send it for Founder too");
/// * no single organisation and an active Founder product policy → the zero-UUID placeholder, which HCG accepts only
///   for that policy;
/// * no organisation otherwise → refused (`no_organisation`); several → refused (`organisation_required`).
/// Origin never invents or remembers an organisation; HCG still decides membership on every `/check`.
public enum OrganisationChoice: Equatable, Sendable {
    case organisation(String)
    case founderPlaceholder
    case refused(String)

    public struct Me: Decodable, Sendable {
        public struct User: Decodable, Sendable { public var id: String; public var email: String?; public var display_name: String? }
        public struct Org: Decodable, Sendable { public var org_id: String }
        public var user: User?
        public struct Policy: Decodable, Sendable { public var active: Bool?; public var policy_key: String? }
        public var organisations: [Org]?
        public var product_policy: Policy?
        public var revalidate_after_seconds: Int?
    }

    public static func resolve(_ me: Me) -> OrganisationChoice {
        let orgs = (me.organisations ?? []).map(\.org_id).filter { UUID(uuidString: $0) != nil }
        if orgs.count == 1 { return .organisation(orgs[0].lowercased()) }
        if me.product_policy?.active == true && me.product_policy?.policy_key == "founder_owner_all_products" { return .founderPlaceholder }
        return .refused(orgs.isEmpty ? "no_organisation" : "organisation_required")
    }

    public var orgId: String? {
        switch self {
        case .organisation(let id): return id
        case .founderPlaceholder: return CentralPermissionClient.noOrganisation
        case .refused: return nil
        }
    }
}

/// Asks HCG's Ecosystem API (`POST {base}/check`) with the signed-in person's own token.
/// Only `allowed === true` allows; any other answer, error or outage refuses. Allows are cached 60 s,
/// refusals 10 s; a 401 clears the cache.
public final class CentralPermissionClient: @unchecked Sendable {
    public let ecosystemBase: URL
    private let http = HTTPClient(timeout: 6)
    private let lock = NSLock()
    private var cache: [String: (PermissionDecision, Date)] = [:]
    private var organisations: [String: (OrganisationChoice, Date)] = [:]

    public init(ecosystemBase: URL) { self.ecosystemBase = ecosystemBase }

    /// No organisation: HCG's placeholder, valid only for an active Founder product policy.
    public static let noOrganisation = "00000000-0000-0000-0000-000000000000"

    public func clearCache() { lock.lock(); cache.removeAll(); organisations.removeAll(); lock.unlock() }

    private func tokenKey(_ token: String) -> String { String(Encoding.sha256Hex(Data(token.utf8)).prefix(16)) }

    /// The signed-in account from `GET {base}/me` (HCG accepted the token). Used for production sign-in; Origin keeps
    /// no account record of its own beyond this display copy.
    public func account(token: String) async throws -> CentralAccount {
        try HTTPClient.checkTransport(ecosystemBase)
        let r: HTTPClientResponse
        do {
            r = try await http.send(method: "GET", url: ecosystemBase.appendingPathComponent("me"),
                                    headers: ["Authorization": "Bearer \(token)"], body: nil)
        } catch { throw CentralError.unreachable("HCG's Ecosystem API could not be reached.") }
        if r.status == 401 { throw CentralError.unauthorized("HCG did not accept this sign-in.") }
        guard r.status == 200, let me = try? JSONDecoder().decode(OrganisationChoice.Me.self, from: r.body), let user = me.user else {
            throw CentralError.malformed("Unexpected answer from GET /me (HTTP \(r.status)).")
        }
        return CentralAccount(accountId: user.id, email: user.email ?? "", displayName: user.display_name ?? user.email ?? user.id,
                              verified: true, mayOwnGateways: false, environment: CentralMode.production.wireEnvironment)
    }

    /// `GET {base}/me` → the organisation to send. Cached for HCG's `revalidate_after_seconds` (default 60).
    /// Throws `session_ended` on 401 and `central_unavailable` on any other failure (fail closed).
    public func organisation(token: String, now: Date) async -> Result<OrganisationChoice, PermissionFailure> {
        let key = tokenKey(token)
        lock.lock()
        if let (c, until) = organisations[key], until > now { lock.unlock(); return .success(c) }
        lock.unlock()
        do {
            try HTTPClient.checkTransport(ecosystemBase)
            let r = try await http.send(method: "GET", url: ecosystemBase.appendingPathComponent("me"),
                                        headers: ["Authorization": "Bearer \(token)"], body: nil)
            if r.status == 401 { clearCache(); return .failure(.init(reason: "session_ended", layer: "identity")) }
            guard r.status == 200, let me = try? JSONDecoder().decode(OrganisationChoice.Me.self, from: r.body) else {
                return .failure(.init(reason: "central_unavailable", layer: nil))
            }
            let choice = OrganisationChoice.resolve(me)
            let ttl = TimeInterval(min(max(me.revalidate_after_seconds ?? 60, 0), 300))
            lock.lock(); organisations[key] = (choice, now.addingTimeInterval(ttl)); lock.unlock()
            return .success(choice)
        } catch {
            return .failure(.init(reason: "central_unavailable", layer: nil))
        }
    }

    private func cached(_ key: String, now: Date) -> PermissionDecision? {
        lock.lock(); defer { lock.unlock() }
        if let (d, until) = cache[key], until > now { return d }
        return nil
    }

    private func store(_ d: PermissionDecision, key: String, now: Date) {
        lock.lock(); defer { lock.unlock() }
        cache[key] = (d, now.addingTimeInterval(d.allowed ? 60 : 10))
    }

    public func check(_ feature: OriginFeature, token: String, organisation: String?, now: Date) async -> PermissionDecision {
        if feature.isExecutionRelated && !ExecutionPolicy.enabledInThisBuild {
            return PermissionDecision(feature: feature, allowed: false, reason: "execution_disabled", layer: "local", at: now, source: "local")
        }
        let org: String
        if let organisation { org = organisation } else {
            switch await self.organisation(token: token, now: now) {
            case .failure(let f):
                return PermissionDecision(feature: feature, allowed: false, reason: f.reason, layer: f.layer, at: now, source: "central")
            case .success(let choice):
                guard let id = choice.orgId else {
                    if case .refused(let reason) = choice {
                        return PermissionDecision(feature: feature, allowed: false, reason: reason, layer: "organisation", at: now, source: "central")
                    }
                    return PermissionDecision(feature: feature, allowed: false, reason: "denied", layer: nil, at: now, source: "central")
                }
                org = id
            }
        }
        let key = "\(tokenKey(token))|\(org)|\(feature.rawValue)"
        if let d = cached(key, now: now) { return d }

        struct Body: Encodable { var org_id: String; var product_id: String; var feature_key: String }
        struct Answer: Decodable { var allowed: Bool?; var reason: String?; var layer: String? }
        var decision: PermissionDecision
        do {
            try HTTPClient.checkTransport(ecosystemBase)
            let url = ecosystemBase.appendingPathComponent("check")
            let r = try await http.send(method: "POST", url: url, headers: ["Authorization": "Bearer \(token)"],
                                        body: Wire.encode(Body(org_id: org, product_id: OriginFeature.productId, feature_key: feature.rawValue)))
            if r.status == 401 {
                clearCache()
                return PermissionDecision(feature: feature, allowed: false, reason: "session_ended", layer: "identity", at: now, source: "central")
            }
            guard r.status == 200, let a = try? JSONDecoder().decode(Answer.self, from: r.body) else {
                decision = PermissionDecision(feature: feature, allowed: false, reason: r.status == 200 ? "malformed_answer" : "central_unavailable",
                                              layer: nil, at: now, source: "central")
                return decision // not cached: retry next time
            }
            decision = PermissionDecision(feature: feature, allowed: a.allowed == true, reason: a.allowed == true ? "allowed" : (a.reason ?? "denied"),
                                          layer: a.layer, at: now, source: "central")
        } catch {
            return PermissionDecision(feature: feature, allowed: false, reason: "central_unavailable", layer: nil, at: now, source: "central")
        }
        store(decision, key: key, now: now)
        return decision
    }
}
