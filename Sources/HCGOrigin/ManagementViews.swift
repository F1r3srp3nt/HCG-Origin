import SwiftUI
import AppKit
import HCGOriginCore
import HCGOriginProtocol

// Origin 0.4.0: the owner-facing management interface for HCG Server.
// Enrollment and communication are HCG Server's (Device Link for apps, agent pairing for computers).
// Origin creates HCG Server invitations, shows what HCG Server reports, and performs owner decisions there.

/// Primary action: add a device through HCG Server. Replaces Origin's own "Start Pairing" (retired gateway).
struct AddDeviceButton: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    var body: some View {
        if s.connectorGateway == .legacyEnabled {
            PairingButton(s: s)
        } else {
            Button { model.showAddDevice = true } label: { Label("Add Device", systemImage: "plus.viewfinder") }
                .hcgPrimaryButton()
                .disabled(model.busy)
                .help(s.server.connection == nil ? "Connect HCG Server first (Account & Settings)." : "Create an HCG Server invitation for a computer or an HCG app.")
        }
    }
}

struct AddDeviceSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add a device").font(.title2.weight(.semibold))
                    Text("Devices enroll with HCG Server on this Mac. Origin creates the invitation; HCG Server checks the device; you approve it here.")
                        .font(.callout).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Done") { dismiss() }.hcgButton()
            }
            if let s, s.server.connection == nil {
                Panel {
                    Text("Origin is not connected to HCG Server. Connect it in Account & Settings first — Origin no longer pairs devices itself.")
                        .font(.callout).foregroundStyle(HCG.textDim)
                    Button("Open Account & Settings") { dismiss(); model.section = .settings }.hcgButton()
                }
            } else if let s {
                Picker("Device", selection: $model.addDeviceTab) {
                    Text("Computer (HCG Server agent)").tag(0)
                    Text("HCG app (Device Link)").tag(1)
                }
                .pickerStyle(.segmented)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if model.addDeviceTab == 0 { ComputerSteps(s: s) } else { AppSteps(s: s) }
                        InvitationPanel(s: s)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 720, height: 640)
        .background(HCG.obsidian)
        .foregroundStyle(HCG.text)
    }
}

/// The current HCG Server invitation (single use). The same `hcg1-` code works for a computer or an app.
struct InvitationPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    var body: some View {
        Panel("Invitation") {
            if let code = model.serverInvitationCode {
                HStack(alignment: .top, spacing: 16) {
                    QRCodeView(text: code).frame(width: 140, height: 140).padding(8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(code).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled).lineLimit(6)
                        if let inv = s.server.lastInvitation {
                            Text("\(inv.id) · single use · expires \(Fmt.ago(inv.expiresAt, now: s.now))").font(.caption).foregroundStyle(HCG.textFaint)
                        }
                        HStack {
                            Button("Copy Code") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string)
                            }.hcgButton()
                            Button("New Invitation") { model.createServerInvitation() }.hcgButton().disabled(model.busy)
                        }
                    }
                }
                Text("An invitation lets one device ask to join. It approves nothing: the request waits in Connection Requests for your review.")
                    .font(.caption).foregroundStyle(HCG.textDim)
            } else {
                Text("Create a single-use HCG Server invitation (valid 10 minutes).").font(.callout).foregroundStyle(HCG.textDim)
                Button("Create Invitation") { model.createServerInvitation() }.hcgPrimaryButton().disabled(model.busy)
            }
        }
    }
}

struct ComputerSteps: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    var body: some View {
        Panel("1 · Install HCG Server on the other computer") {
            if let problems = s.server.packageInfo?.problems, !problems.isEmpty {
                Text("Not offered by HCG Server: " + problems.joined(separator: "; ")).font(.caption).foregroundStyle(HCG.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if s.server.packages.isEmpty {
                Text("HCG Server on this Mac offers no agent packages yet. Build them with HCG Server's scripts/package-agent.sh and start HCG Server with HCG_PACKAGES_DIR set (or set its packages folder in HCG Server's settings). Origin offers only what HCG Server lists.")
                    .font(.callout).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Packages HCG Server offers (checked against its manifest; Origin verifies the SHA-256 again when saving):")
                    .font(.caption).foregroundStyle(HCG.textDim)
                ForEach(s.server.packages) { p in
                    HStack(spacing: 8) {
                        Image(systemName: PackageText.symbol(p)).foregroundStyle(HCG.cyan).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PackageText.title(p)).font(.callout.weight(.semibold))
                            Text("\(p.name) · \(ByteCountFormatter.string(fromByteCount: p.size, countStyle: .file)) · SHA-256 \(p.sha256.prefix(12))…")
                                .font(HCG.monoSmall).foregroundStyle(HCG.textFaint)
                        }
                        Spacer()
                        if p.matchesAgent == false { Badge(text: "VERSION DIFFERS", tone: .err).help(p.detail ?? "") }
                        Badge(text: p.support.uppercased(), tone: p.isSupported ? .ok : .warn)
                        Button("Save to Downloads") { model.saveServerPackage(p) }.hcgButton().disabled(model.busy)
                    }
                }
            }
        }
        Panel("2 · Join from that computer") {
            Text("Copy the package to the other computer, unpack it and start the agent (`./hcg-agent run`). Then, on that computer:")
                .font(.callout).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
            Text("./hcg-agent join \(model.serverInvitationCode ?? "<invitation code>")")
                .font(HCG.monoSmall).textSelection(.enabled).padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(HCG.raised))
            Text("Windows (preview): .\\hcg-agent.exe join <code> in PowerShell. The request appears in Connection Requests. Compare its key fingerprint with `hcg-agent fingerprint` on that computer, choose only the permissions it needs, then approve. No permission allows running commands.")
                .font(.caption).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AppSteps: View {
    let s: GatewaySnapshot
    var body: some View {
        Panel("HCG apps pair through HCG Server Device Link") {
            let link = s.server.link
            FieldRow(label: "Device Link", value: link?.configured == true
                     ? "Configured with HCG Connect · apps: \((link?.trustedApps ?? []).joined(separator: ", "))"
                     : "HCG Connect not configured on HCG Server")
            FieldRow(label: "Local development", value: link?.localDevelopmentPairing == true
                     ? "ON — apps pair without an HCG account, on this server only"
                     : "Off")
            if link?.configured != true && link?.localDevelopmentPairing != true {
                Text("Apps cannot pair yet: Device Link needs HCG Connect clients that central HCG has not issued. For development on this server only, HCG Server's owner can turn on local development pairing in HCG Server (`hcg-agent link dev-mode on --i-approve-local-development-pairing`). Origin does not change that setting.")
                    .font(.caption).foregroundStyle(HCG.warn).fixedSize(horizontal: false, vertical: true)
            }
            Text("In HCG Sentinel, Nexus or Terminal choose Pair with HCG Server and enter the invitation. The request appears in Connection Requests; compare the key shown on the device, then approve. Remote actions stay disabled.")
                .font(.caption).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

enum PackageText {
    static func title(_ p: ServerPackage) -> String {
        let os: String
        if p.platform.hasPrefix("darwin") { os = "macOS" } else if p.platform.hasPrefix("windows") { os = "Windows" } else if p.platform.hasPrefix("linux") { os = "Linux" } else { os = p.platform }
        let arch = p.platform.hasSuffix("arm64") ? "Apple silicon / ARM64" : (p.platform.hasSuffix("amd64") ? (os == "macOS" ? "Intel" : "x64") : "")
        return "\(os)\(arch.isEmpty ? "" : " (\(arch))") agent \(p.version)\(p.format == "zip" ? " (ZIP)" : "")"
    }
    static func symbol(_ p: ServerPackage) -> String {
        p.platform.hasPrefix("darwin") ? "laptopcomputer" : (p.platform.hasPrefix("windows") ? "pc" : "server.rack")
    }
}

/// A computer's join request: the owner compares the key, picks a grant (subset of the request), approves.
struct ComputerReviewSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let r: ServerJoinRequest
    @State private var chosen: Set<String> = []
    @State private var allFolders = false
    @State private var keyCompared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review \(r.device.name)").font(.title2.weight(.semibold))
            Panel("Computer") {
                FieldRow(label: "Platform", value: "\(r.device.platform ?? "?") · agent \(r.device.agentVersion ?? "?")")
                FieldRow(label: "From", value: r.observedFrom ?? r.peerAddress ?? "?")
                FieldRow(label: "Key fingerprint", value: r.device.fingerprint, mono: true, selectable: true)
                Toggle("The other computer shows this same fingerprint (`hcg-agent fingerprint`)", isOn: $keyCompared)
            }
            Panel("What this computer may do here (only what it asked for)") {
                ForEach(r.requested.permissions, id: \.self) { p in
                    Toggle(isOn: Binding(get: { chosen.contains(p) }, set: { if $0 { chosen.insert(p) } else { chosen.remove(p) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ServerPermission.describe(p))
                            Text(p).font(HCG.monoSmall).foregroundStyle(HCG.textFaint)
                        }
                    }
                }
                if r.requested.permissions.contains(where: { $0.hasPrefix("files.") }) {
                    Toggle("All shared folders (otherwise none)", isOn: $allFolders)
                }
                Text("It offers this Mac: \(r.offered.permissions.joined(separator: ", ")). No permission runs commands.")
                    .font(.caption).foregroundStyle(HCG.textDim)
            }
            HStack {
                Button("Reject") { model.rejectServerComputer(r); dismiss() }.hcgButton()
                Spacer()
                Button("Cancel") { dismiss() }.hcgButton()
                Button("Approve") {
                    model.approveServerComputer(r, grant: ServerGrant(permissions: r.requested.permissions.filter { chosen.contains($0) },
                                                                      roots: allFolders ? ["*"] : []))
                    dismiss()
                }
                .hcgPrimaryButton()
                .disabled(!keyCompared || model.busy)
            }
        }
        .padding(24)
        .frame(width: 600)
        .background(HCG.obsidian)
        .foregroundStyle(HCG.text)
        .onAppear { chosen = Set(r.requested.permissions).intersection(ServerPermission.preselected) }
    }
}

struct ComputerRequestRow: View {
    @EnvironmentObject var model: AppModel
    let r: ServerJoinRequest
    let now: Date
    var body: some View {
        Panel {
            HStack(alignment: .top) {
                Image(systemName: "desktopcomputer").foregroundStyle(HCG.cyan)
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.device.name).font(.headline)
                    Text("\(r.device.platform ?? "?") · agent \(r.device.agentVersion ?? "?") · from \(r.observedFrom ?? r.peerAddress ?? "?")")
                        .font(.caption).foregroundStyle(HCG.textDim)
                    Text("Asks for: \(r.requested.permissions.joined(separator: ", "))").font(.caption).foregroundStyle(HCG.textDim)
                    Text("Key \(KeyFingerprint.short(r.device.fingerprint)) · \(Fmt.ago(r.receivedAt, now: now))").font(HCG.monoSmall).foregroundStyle(HCG.textFaint)
                }
                Spacer()
                Badge(text: r.status.uppercased(), tone: r.status == "pending" ? .warn : (r.status == "approved" ? .ok : .err))
            }
            if r.status == "pending" {
                HStack {
                    Button("Review and Approve…") { model.reviewingComputer = r }.hcgPrimaryButton()
                    Button("Reject") { model.rejectServerComputer(r) }.hcgButton()
                    Spacer()
                    Text("Expires \(Fmt.ago(r.expiresAt, now: now))").font(.caption).foregroundStyle(HCG.textFaint)
                }
            }
        }
    }
}

struct ComputerRow: View {
    @EnvironmentObject var model: AppModel
    let d: ServerPairedDevice
    let now: Date
    var body: some View {
        Panel {
            HStack(alignment: .top) {
                StatusDot(tone: tone, pulsing: d.status.verified && !d.isRevoked)
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.name).font(.headline)
                    Text("\(d.platform ?? "?") · agent \(d.agentVersion ?? "?") · \(d.relationship == "enrolled-here" ? "joined this HCG Server" : "this HCG Server joined it")")
                        .font(.caption).foregroundStyle(HCG.textDim)
                    Text("May here: \(list(d.grantedToPeer)) · offers: \(list(d.grantedByPeer))").font(.caption).foregroundStyle(HCG.textDim)
                    Text("Key \(KeyFingerprint.short(d.fingerprint)) · last seen \(Fmt.ago(d.lastSeen, now: now))\(d.status.detail.map { " · \($0)" } ?? "")")
                        .font(HCG.monoSmall).foregroundStyle(HCG.textFaint)
                }
                Spacer()
                Badge(text: label, tone: tone)
            }
            if !d.isRevoked {
                HStack {
                    Button("Check Now") { model.checkServerComputer(d) }.hcgButton()
                    Button("Remove from HCG Server") { model.revokeServerComputer(d) }.hcgButton()
                }
            }
        }
    }
    func list(_ g: ServerGrant) -> String { g.permissions.isEmpty ? "nothing" : g.permissions.joined(separator: ", ") }
    var tone: Tone { d.isRevoked || d.revokedByPeerAt != nil ? .err : (d.status.verified ? .ok : (d.status.reachable ? .warn : .neutral)) }
    var label: String {
        if d.isRevoked { return "REMOVED" }
        if d.revokedByPeerAt != nil { return "REMOVED BY PEER" }
        return d.status.verified ? "VERIFIED" : (d.status.reachable ? "REACHABLE" : "NOT CHECKED")
    }
}

/// Origin's retired Connector gateway and what is kept from it.
struct LegacyGatewayPanel: View {
    let s: GatewaySnapshot
    var body: some View {
        Panel("Origin Connector gateway") {
            HStack(spacing: 10) {
                StatusDot(tone: .neutral)
                Text("Retired").font(.headline)
                Spacer()
                Badge(text: "NOTHING LISTENS", tone: .neutral)
            }
            Text("Since 0.4.0 devices enroll and communicate through HCG Server. Origin opens no port (\(s.settings.listenPort) stays free) and creates no gateway key.")
                .font(.caption).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
            if s.hasLegacyRecords || !s.gatewayFingerprint.isEmpty {
                FieldRow(label: "Kept records", value: "\(s.devices.count) device(s), \(s.requests.count) request(s) — read-only")
                if !s.gatewayFingerprint.isEmpty {
                    FieldRow(label: "Kept gateway key", value: KeyFingerprint.short(s.gatewayFingerprint), mono: true)
                }
            }
        }
    }
}
