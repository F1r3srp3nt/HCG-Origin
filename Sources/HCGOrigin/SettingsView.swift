import SwiftUI
import HCGOriginCore
import HCGOriginProtocol

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Account & Settings", subtitle: "HCG sign-in, the HCG Server connection, permissions and background operation.")
                VStack(alignment: .leading, spacing: 16) {
                    AccountPanel(s: s)
                    HCGServerSettingsPanel(s: s)
                    PermissionsPanel(s: s)
                    if s.connectorGateway == .legacyEnabled {
                        HStack(alignment: .top, spacing: 16) {
                            IdentityPanel(s: s)
                            ConnectionPanel(s: s)
                        }
                    } else {
                        LegacyGatewayPanel(s: s)
                    }
                    DiagnosticsPanel(s: s)
                    BackgroundPanel(s: s)
                    AboutPanel(s: s)
                }
                .padding(.horizontal, 28).padding(.bottom, 28)
            }
        }
    }
}

struct AccountPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    @State private var email = ""
    @State private var name = ""
    @State private var devURL = ""

    var body: some View {
        Panel("HCG account and central service") {
            Picker("Central service", selection: Binding(get: { s.settings.centralMode }, set: { model.setMode($0) })) {
                Text("Production HCG").tag(CentralMode.production)
                Text("Local development service (not HCG)").tag(CentralMode.development)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 520)

            switch s.settings.centralMode {
            case .production: production
            case .development: development
            }
        }
        .onAppear { devURL = s.settings.developmentServiceURL }
    }

    @ViewBuilder var production: some View {
        if s.production.isComplete {
            FieldRow(label: "HCG Connect issuer", value: s.production.hcgConnectIssuer, mono: true)
            FieldRow(label: "Client ID", value: s.production.hcgConnectClientID, mono: true)
            FieldRow(label: "Ecosystem API", value: s.production.ecosystemAPIBase, mono: true)
            if let a = s.account {
                FieldRow(label: "Signed in", value: "\(a.displayName) · \(a.email)")
                Button("Sign Out") { model.signOut() }.hcgButton()
            } else {
                Button("Sign in with HCG Connect…") { model.signInWithHCGConnect() }.hcgPrimaryButton()
                Text("Opens the HCG sign-in page in a secure browser session. Origin never sees your password.")
                    .font(.caption).foregroundStyle(HCG.textDim)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(HCG.warn)
                VStack(alignment: .leading, spacing: 6) {
                    Text("HCG sign-in is unavailable").font(.headline)
                    Text("HCG Origin has no issued HCG Connect registration yet. Nothing has been assumed or invented. Owner actions on HCG Server are attributed to the local owner of this Mac until then. Missing:")
                        .font(.callout).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
                    ForEach(s.production.problems, id: \.self) { p in
                        Label(p, systemImage: "circle.dashed").font(.callout).foregroundStyle(HCG.textDim)
                    }
                    Text("See docs/CENTRAL-HANDOFF.md (revision 4) for the registration request.")
                        .font(.caption).foregroundStyle(HCG.textFaint)
                }
            }
            Button("Sign in with HCG Connect…") {}.hcgPrimaryButton().disabled(true)
        }
    }

    @ViewBuilder var development: some View {
        Text("The local development service stands in for HCG Connect and ERP so the enrollment flow can be tested on this Mac. Its accounts are not HCG accounts and its approvals are not HCG verification.")
            .font(.callout).foregroundStyle(HCG.warn).fixedSize(horizontal: false, vertical: true)
        HStack {
            TextField("Development service URL", text: $devURL).textFieldStyle(.roundedBorder).font(HCG.monoSmall)
            Button("Apply") {
                let url = devURL
                model.update { $0.developmentServiceURL = url }
            }.hcgButton().disabled(devURL == s.settings.developmentServiceURL)
        }
        .frame(maxWidth: 620)
        if let a = s.account {
            FieldRow(label: "Development account", value: "\(a.displayName) · \(a.email)")
            FieldRow(label: "Account ID", value: a.accountId, mono: true)
            Button("Sign Out") { model.signOut() }.hcgButton()
        } else {
            HStack {
                TextField("Email for the development account", text: $email).textFieldStyle(.roundedBorder)
                TextField("Display name", text: $name).textFieldStyle(.roundedBorder)
                Button("Sign In to Development Service") {
                    model.signInDevelopment(email: email, name: name.isEmpty ? email : name)
                }
                .hcgPrimaryButton()
                .disabled(!email.contains("@") || model.busy)
            }
            .frame(maxWidth: 760)
        }
    }
}

struct IdentityPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    @State private var name = ""

    var body: some View {
        Panel("Gateway identity") {
            HStack {
                TextField("Gateway name", text: $name).textFieldStyle(.roundedBorder)
                Button("Rename") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    model.update { $0.gatewayName = n }
                }.hcgButton().disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == s.settings.gatewayName)
            }
            FieldRow(label: "Key fingerprint", value: s.gatewayFingerprint, mono: true, selectable: true)
            FieldRow(label: "Key storage", value: s.keyStorage)
            FieldRow(label: "Proposed gateway ID", value: s.proposedGatewayId + " (local, not issued)", mono: true)
            FieldRow(label: "Issued gateway ID", value: s.registration.map { "\($0.gatewayId) (\($0.environment))" } ?? "Not issued", mono: true, selectable: true)
            FieldRow(label: "Secrets", value: s.secretStorage)
            FieldRow(label: "Data folder", value: OriginPaths.dataDirectory().path, mono: true, selectable: true)
        }
        .onAppear { name = s.settings.gatewayName }
    }
}

struct ConnectionPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    @State private var port = ""

    var body: some View {
        Panel("Connection") {
            FieldRow(label: "Status", value: status)
            FieldRow(label: "Transport", value: TransportText.summary(s.transport))
            if case .tls13Pinned(let fp, let storage)? = s.transport {
                FieldRow(label: "TLS key fingerprint", value: fp, mono: true, selectable: true)
                FieldRow(label: "TLS key storage", value: storage)
            }
            HStack {
                Text("Port").foregroundStyle(HCG.textDim).frame(width: 150, alignment: .leading)
                TextField("47700", text: $port).textFieldStyle(.roundedBorder).frame(width: 80)
                Button("Apply") {
                    if let p = UInt16(port), p >= 1024 { model.update { $0.listenPort = p } }
                }.hcgButton().disabled(UInt16(port) == nil || UInt16(port) == s.settings.listenPort)
                Spacer(minLength: 0)
            }
            Button("Restart Listener") { model.restartListener() }.hcgButton()
            Toggle(isOn: Binding(get: { s.settings.allowLocalNetwork }, set: { v in model.update { $0.allowLocalNetwork = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accept devices on the local network")
                    Text("Off: only clients on this Mac can reach Origin. On: devices on your private network connect over TLS 1.3 to this gateway's pinned certificate and still need a valid invitation and ERP approval. macOS may ask for Local Network permission.")
                        .font(.caption).foregroundStyle(HCG.textDim).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            Stepper(value: Binding(get: { s.settings.invitationTTLSeconds / 60 },
                                   set: { v in model.update { $0.invitationTTLSeconds = max(1, min(15, v)) * 60 } }),
                    in: 1...15) {
                Text("Invitation lifetime: \(s.settings.invitationTTLSeconds / 60) min")
            }
            FieldRow(label: "Disconnected after", value: "\(s.settings.disconnectAfterSeconds) s without authenticated contact")
            FieldRow(label: "Requests expire after", value: "\(s.settings.requestTTLSeconds / 60) min without a decision")
        }
        .onAppear { port = String(s.settings.listenPort) }
    }

    var status: String {
        switch s.listener {
        case .listening(let a, _): return "Listening on \(a)"
        case .stopped: return "Stopped"
        case .failed(let e): return "Failed: \(e)"
        case .retired: return "Retired — nothing listens"
        }
    }
}

struct BackgroundPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot

    var body: some View {
        Panel("Background operation") {
            Toggle(isOn: Binding(get: { s.settings.keepRunningInBackground },
                                 set: { v in model.update { $0.keepRunningInBackground = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep HCG Origin running when the window is closed")
                    Text(s.settings.keepRunningInBackground
                         ? "On — a menu bar icon shows HCG Server's status and pending requests while the window is closed. Quit from that menu."
                         : "Off — closing the window quits HCG Origin. HCG Server keeps running on its own.")
                        .font(.caption).foregroundStyle(HCG.textDim)
                }
            }
            .toggleStyle(.switch)
            Toggle(isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpenAtLogin($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open HCG Origin when I log in")
                    Text(model.loginItemStatus).font(.caption).foregroundStyle(HCG.textDim)
                }
            }
            .toggleStyle(.switch)
            Text("HCG Origin runs as your normal user account. It installs no helper, daemon or privileged component.")
                .font(.caption).foregroundStyle(HCG.textFaint)
        }
        .onAppear { model.refreshLoginItemStatus() }
    }
}

struct AboutPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    var body: some View {
        Panel("About this build") {
            FieldRow(label: "HCG Origin", value: model.build.summary, mono: true, selectable: true)
            FieldRow(label: "Built", value: model.build.builtAt)
            FieldRow(label: "Contract", value: "\(HCGOriginContract.revision) · devices: \(HCGOriginContract.deviceLinkProtocol) via HCG Server · \(OriginProtocol.version) retired")
            FieldRow(label: "Signing", value: "Ad hoc (development). Not notarized.")
        }
    }
}

struct DiagnosticsPanel: View {
    @EnvironmentObject var model: AppModel
    let s: GatewaySnapshot
    var body: some View {
        Panel("Diagnostics") {
            FieldRow(label: "Listener", value: listener)
            FieldRow(label: "Interface", value: s.settings.allowLocalNetwork ? "All IPv4 interfaces; loopback and private peers only" : "Loopback only (127.0.0.1)")
            FieldRow(label: "Port", value: "\(s.settings.listenPort)")
            if let f = s.listenerFailure {
                FieldRow(label: "Failure", value: "[\(f.kind.rawValue)] \(f.summary)")
                ForEach(f.owners, id: \.pid) { o in
                    FieldRow(label: "Port owner", value: "\(o.command) · process \(o.pid)\(o.isHCGOrigin ? " · HCG Origin" : "")\(o.executablePath.map { " · \($0)" } ?? "")", mono: true, selectable: true)
                }
            }
            if let e = s.startupError { FieldRow(label: "Startup", value: e) }
            FieldRow(label: "Encryption", value: TransportText.summary(s.transport))
            FieldRow(label: "Self-test", value: s.selfTest.map { "\($0.passed ? "Passed" : "Failed") \(Fmt.ago($0.at, now: s.now)) — \($0.detail)" } ?? "Not run")
            HStack {
                if s.connectorGateway == .legacyEnabled {
                    Button("Run Self-Test") { model.runSelfTest() }.hcgButton().disabled(s.transport == nil)
                    Button("Retry Listener") { model.retryListener() }.hcgButton()
                    Button("Use a Free Port") { model.moveToFreePort() }.hcgButton()
                }
                Button("Copy Diagnostics") { model.copyDiagnostics() }.hcgButton()
            }
            Text("Diagnostics contain no tokens, invitation codes or keys. Origin never stops other programs; if another program owns the port, quit it or choose a free port.")
                .font(.caption).foregroundStyle(HCG.textFaint)
        }
    }
    var listener: String {
        switch s.listener {
        case .listening(let a, _): return "Listening on \(a)"
        case .stopped: return "Stopped"
        case .failed(let e): return "Failed — \(e)"
        case .retired: return "Retired — nothing listens (0.4.0)"
        }
    }
}
