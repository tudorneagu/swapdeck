import AppKit
import Charts
import SwiftUI

// MARK: - Root: welcome screens the first time, then the window with its sidebar

struct RootView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("language") private var language = "system"

    var body: some View {
        Group {
            if onboarded { MainWindow() } else { OnboardingView() }
        }
        .id(language)   // redraws every string when the language changes
    }
}

struct MainWindow: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            ZStack(alignment: .top) {
                detail
                if let err = state.lastError { ErrorBar(text: err) { state.lastError = nil } }
            }
            .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 880, minHeight: 600)
        .sheet(isPresented: $state.showAddSheet) { AddAccountSheet() }
    }

    @ViewBuilder private var detail: some View {
        switch state.route {
        case .accounts: AccountsPage()
        case .connectors: ConnectorsPage()
        case .usage: UsagePage()
        case .notifications: NotificationsPage()
        case .settings: SettingsPage()
        case .account(let id):
            if let p = state.profile(id) { AccountPage(profile: p).id(p.id) } else { AccountsPage() }
        }
    }
}

/// A scrolling page with the standard margins.
struct Page<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content() }
                .padding(.horizontal, 32).padding(.vertical, 26)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ErrorBar: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
            Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel(L("Fermer", "Dismiss"))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warn.opacity(0.4)))
        .padding(16)
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        List(selection: Binding(get: { Optional(state.route) }, set: { if let r = $0 { state.route = r } })) {
            Label(L("Comptes", "Accounts"), systemImage: "person.2").tag(Route.accounts)
            Label(L("Connecteurs et MCP", "Connectors & MCP"), systemImage: "puzzlepiece.extension").tag(Route.connectors)
            Label(L("Utilisation", "Usage"), systemImage: "chart.bar").tag(Route.usage)
            Label(L("Notifications", "Notifications"), systemImage: "bell").tag(Route.notifications)

            Section(L("Comptes", "Accounts")) {
                ForEach(state.profiles) { p in
                    HStack(spacing: 9) {
                        AccountBadge(profile: p, size: 20)
                        Text(p.name).lineLimit(1)
                        if state.running.contains(p.id) { StatusDot(color: Theme.ok).scaleEffect(0.75) }
                        Spacer(minLength: 4)
                        if let c = state.shortcut(for: p), HotKeys.enabled {
                            Text(c.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(Route.account(p.id))
                    .contextMenu {
                        Button(L("Ouvrir", "Open")) { state.open(p) }
                        Button(L("Connexion sûre", "Safe sign-in")) { state.safeSignIn(p) }
                    }
                }
                Button { state.showAddSheet = true } label: {
                    Label(L("Ajouter un compte…", "Add account…"), systemImage: "plus")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button { state.route = .settings } label: {
                Label(L("Réglages", "Settings"), systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7)
                        .fill(state.route == .settings ? Color.primary.opacity(0.1) : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(10)
        }
    }
}

// MARK: - Accounts

struct AccountsPage: View {
    @EnvironmentObject var state: AppState
    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        Page {
            PageHeader(title: L("Comptes", "Accounts"), subtitle: subtitle) {
                Menu {
                    ForEach(state.profiles) { p in Button(p.name) { state.safeSignIn(p) } }
                } label: { Label(L("Connexion sûre", "Safe sign-in"), systemImage: "lock") }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L("Le prochain lien de connexion ira à ce compte, quoi qu’il arrive (2 min).",
                        "The next sign-in link goes to this account, whatever happens (2 min)."))
                Button { state.showAddSheet = true } label: { Label(L("Ajouter", "Add"), systemImage: "plus") }
                    .buttonStyle(.primaryAction)
            }
            if let e = state.lastEvent, state.unseenEvent { EventCard(event: e) }
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(state.profiles) { AccountCard(profile: $0) }
                AddAccountTile()
            }
            HealthCard()
        }
    }

    private var subtitle: String {
        let n = state.profiles.count
        let target = state.health.linkTargetName ?? state.frontProfile?.name ?? "—"
        return LinkBroker.active
            ? L("\(n) comptes · les liens de connexion vont à \(target)", "\(n) accounts · sign-in links go to \(target)")
            : L("\(n) comptes", "\(n) accounts")
    }
}

@MainActor func statusText(_ state: AppState, _ p: Profile) -> String {
    if let b = state.busy[p.id] { return b }
    if state.pendingRefresh.contains(p.id) { return L("Mise à jour en attente", "Update waiting") }
    if !state.isSignedIn(p) { return L("Pas encore connecté", "Not signed in yet") }
    if state.running.contains(p.id) {
        return state.lastActiveID == p.id ? L("Au premier plan", "In front") : L("Ouvert", "Open")
    }
    return L("Fermé", "Closed")
}

struct AccountCard: View {
    @EnvironmentObject var state: AppState
    let profile: Profile

    var body: some View {
        let p = profile
        let u = state.usage[p.id]
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AccountBadge(profile: p, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(.system(size: 17, weight: .bold))
                    HStack(spacing: 6) {
                        StatusDot(color: state.running.contains(p.id) ? Theme.ok : Color.secondary.opacity(0.5))
                        Text(statusText(state, p)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if HotKeys.enabled { KeyComboView(combo: state.shortcut(for: p)).scaleEffect(0.85) }
            }
            HStack(spacing: 16) {
                UsageMeter(label: L("5 heures", "5-hour"), value: u?.fiveHour, tint: p.color, big: false)
                UsageMeter(label: L("Semaine", "Week"), value: u?.week, tint: p.color, big: false)
            }
            HStack(spacing: 8) {
                Button(state.running.contains(p.id) ? L("Afficher", "Show") : L("Ouvrir", "Open")) { state.open(p) }
                    .buttonStyle(.primaryAction)
                    .disabled(state.busy[p.id] != nil)
                Button(L("Détails", "Details")) { state.route = .account(p.id) }.buttonStyle(.soft)
                Spacer()
                Text(p.isPrimary ? L("App principale", "Main app") : L("Copie", "Copy"))
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .card()
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            state.lastActiveID == p.id ? p.color : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.open(p) }
    }
}

private struct AddAccountTile: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Button { state.showAddSheet = true } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 22, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Theme.accent.opacity(0.1)))
                    .foregroundStyle(Theme.accent)
                Text(L("Ajouter un compte", "Add an account")).font(.headline)
                Text(L("Une copie de Claude avec sa propre connexion", "A copy of Claude with its own sign-in"))
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 170)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct EventCard: View {
    @EnvironmentObject var state: AppState
    let event: TaskEvent
    var body: some View {
        let p = state.profile(event.profileID)
        HStack(spacing: 12) {
            Image(systemName: event.kind == .finished ? "checkmark" : "questionmark")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Circle().fill(Theme.accent))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(p?.name ?? "?") · ").bold() + Text(event.kind == .finished
                    ? L("tâche Claude Code terminée", "Claude Code task finished")
                    : L("Claude Code attend ta réponse", "Claude Code needs your input"))
                Text(event.date, style: .relative).font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer()
            if let p { Button(L("Ouvrir", "Open")) { state.unseenEvent = false; state.open(p) }.buttonStyle(.soft(Theme.accent)) }
            Button { state.unseenEvent = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L("Fermer", "Dismiss"))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.09)))
    }
}

struct HealthCard: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let ok = state.health.problems.isEmpty
        HStack(alignment: .top, spacing: 10) {
            StatusDot(color: ok ? Theme.ok : Theme.warn).padding(.top, 5)
            VStack(alignment: .leading, spacing: 4) {
                if ok {
                    Text(L("Tout va bien", "All good")).font(.callout.weight(.semibold))
                    Text(LinkBroker.active && LinkBroker.ownsScheme()
                         ? L("Les liens de connexion passent par Swapdeck.", "Sign-in links are routed by Swapdeck.")
                         : L("Les liens de connexion vont à l’app Claude principale.", "Sign-in links go to the main Claude app."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(state.health.problems, id: \.self) { Text($0).font(.callout) }
                }
            }
            Spacer()
            Button(L("Vérifier", "Check again")) { state.runHealthCheck() }.buttonStyle(.soft)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill((ok ? Theme.ok : Theme.warn).opacity(0.08)))
    }
}

// MARK: - One account

private struct UsagePoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct AccountPage: View {
    @EnvironmentObject var state: AppState
    let profile: Profile

    @State private var draft: Profile
    @State private var confirmRemove = false
    @State private var extMessage: String?
    @State private var refresh = 0
    @State private var copied = false

    init(profile: Profile) {
        self.profile = profile
        _draft = State(initialValue: profile)
    }

    private let columns = [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), spacing: 16, alignment: .top)]

    var body: some View {
        let p = state.profile(profile.id) ?? profile
        Page {
            HStack(spacing: 16) {
                AccountBadge(profile: p, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(.system(size: 30, weight: .heavy)).tracking(-0.5)
                    HStack(spacing: 6) {
                        StatusDot(color: state.running.contains(p.id) ? Theme.ok : Color.secondary.opacity(0.5))
                        Text(statusText(state, p))
                        Text("·")
                        Text(p.isPrimary ? L("App Claude principale", "Main Claude app") : L("Copie avec sa propre connexion", "Copy with its own sign-in"))
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Connexion sûre", "Safe sign-in")) { state.safeSignIn(p) }.buttonStyle(.soft)
                    .help(L("Le prochain lien de connexion ira à ce compte (2 min).", "The next sign-in link goes to this account (2 min)."))
                Button(state.running.contains(p.id) ? L("Afficher", "Show") : L("Ouvrir", "Open")) { state.open(p) }
                    .buttonStyle(.primaryAction)
            }

            LazyVGrid(columns: columns, spacing: 16) {
                usageCard(p)
                connectorsCard(p)
                extensionsCard(p)
                codeCard(p)
                customizeCard(p)
                if !p.isPrimary { copyCard(p) }
            }
        }
        .confirmationDialog(L("Supprimer Claude \(p.name) ?", "Remove Claude \(p.name)?"), isPresented: $confirmRemove) {
            Button(L("Supprimer l’app, garder ses données", "Remove the app, keep its data")) {
                Task { await state.remove(p, purgeData: false); state.route = .accounts }
            }
            Button(L("Supprimer l’app et ses données", "Remove the app and its data"), role: .destructive) {
                Task { await state.remove(p, purgeData: true); state.route = .accounts }
            }
        } message: {
            Text(L("Le compte Claude lui-même n’est pas touché. Garder les données permet de le rajouter plus tard sans se reconnecter.",
                   "The Claude account itself is not affected. Keeping the data lets you add it back later without signing in again."))
        }
    }

    // Usage with the last 7 days of the weekly limit.
    private func usageCard(_ p: Profile) -> some View {
        let u = state.usage[p.id]
        let points = UsageReader.history(dataDir: p.dataDir).map { UsagePoint(date: $0.date, value: $0.value) }
        return VStack(alignment: .leading, spacing: 14) {
            CardTitle(text: L("Utilisation", "Usage"))
            HStack(spacing: 18) {
                UsageMeter(label: L("Limite 5 heures", "5-hour limit"), value: u?.fiveHour, tint: p.color)
                UsageMeter(label: L("Limite semaine", "Weekly limit"), value: u?.week, tint: p.color)
            }
            if points.count > 1 {
                Chart(points) {
                    AreaMark(x: .value("Date", $0.date), y: .value("%", $0.value))
                        .foregroundStyle(p.color.opacity(0.15))
                    LineMark(x: .value("Date", $0.date), y: .value("%", $0.value))
                        .foregroundStyle(p.color)
                }
                .chartYScale(domain: 0...100)
                .frame(height: 110)
                .accessibilityLabel(L("Limite de la semaine sur 7 jours", "Weekly limit over 7 days"))
            }
            Text(u.map { L("Lu dans Claude ", "Read from Claude ") + $0.observedAt.formatted(.relative(presentation: .named)) }
                 ?? L("Pas encore de données : ouvre ce compte une fois.", "No data yet: open this account once."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private func connectorsCard(_ p: Profile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: L("Connecteurs claude.ai", "claude.ai connectors"))
            Text(L("Gmail, Notion, Linear… sont liés au compte Claude, pas à ce Mac. Ils se gèrent dans l’app, dans Réglages › Connecteurs.",
                   "Gmail, Notion, Linear… belong to the Claude account, not to this Mac. Manage them in the app under Settings › Connectors."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(L("Ouvrir les connecteurs de \(p.name)", "Open \(p.name)’s connectors")) { state.open(p) }
                .buttonStyle(.soft(Theme.accent))
        }
        .card()
    }

    private func extensionsCard(_ p: Profile) -> some View {
        let mine = Extensions.installed(in: p.dataDir).sorted()
        var elsewhere: [String: Profile] = [:]
        for other in state.profiles where other.id != p.id {
            for e in Extensions.installed(in: other.dataDir) where !mine.contains(e) && elsewhere[e] == nil { elsewhere[e] = other }
        }
        let servers = Extensions.localServers(in: p.dataDir).sorted { $0.key < $1.key }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardTitle(text: L("Extensions et MCP locaux", "Extensions & local MCP"))
                Spacer()
                if !elsewhere.isEmpty {
                    Menu(L("Installer depuis…", "Install from…")) {
                        ForEach(elsewhere.keys.sorted(), id: \.self) { e in
                            Button("\(e) (\(elsewhere[e]!.name))") {
                                perform(p) { try Extensions.copy(e, from: elsewhere[e]!.dataDir, to: p.dataDir) }
                            }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
            if mine.isEmpty && servers.isEmpty {
                Text(L("Aucune extension ni serveur MCP local.", "No extensions or local MCP servers."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(mine, id: \.self) { e in
                HStack {
                    Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
                    Text(e).lineLimit(1)
                    Spacer()
                    Button(L("Retirer", "Remove")) { perform(p) { try Extensions.remove(e, from: p.dataDir) } }
                        .buttonStyle(.link)
                }
                .font(.callout)
            }
            ForEach(servers, id: \.key) { name, how in
                HStack {
                    Image(systemName: "server.rack").foregroundStyle(.secondary)
                    Text(name).lineLimit(1)
                    Spacer()
                    Text(how).font(.caption).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            Text(extMessage ?? L("Les réglages des extensions (clés, dossiers) ne sont jamais copiés.",
                                 "Extension settings (keys, folders) are never copied."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(refresh)
        .card()
    }

    private func codeCard(_ p: Profile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Claude Code")
            if let cmd = p.codeCommand {
                HStack {
                    Text(cmd).font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                    Button(copied ? L("Copié", "Copied") : L("Copier", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        copied = true
                    }
                    .buttonStyle(.soft)
                }
                Toggle(L("Me prévenir quand une tâche finit ou attend une réponse", "Notify me when a task finishes or needs input"),
                       isOn: Binding(get: { p.notifyTasks }, set: { var q = p; q.notifyTasks = $0; state.update(q); draft.notifyTasks = $0 }))
                if !p.isPrimary && !ClaudeCode.shellHookInstalled() {
                    Text(L("Pour taper \(cmd) dans le terminal, active-le dans Réglages › Terminal.",
                           "To type \(cmd) in the terminal, turn it on in Settings › Terminal."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(L("Pas de profil Claude Code pour ce compte.", "No Claude Code profile for this account."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func customizeCard(_ p: Profile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: L("Personnaliser", "Customize"))
            TextField(L("Nom", "Name"), text: $draft.name).textFieldStyle(.roundedBorder)
            ColorSwatches(selection: $draft.colorHex)
            Toggle(L("Ouvrir à la connexion au Mac", "Open when I log in"), isOn: $draft.openAtLogin)
            HStack {
                Text(L("Raccourci", "Shortcut")).font(.callout)
                Spacer()
                ShortcutRecorder(combo: state.shortcut(for: p),
                                 conflict: state.hotkeyFailures.contains("account.\(p.id)"),
                                 allowClear: ShortcutPrefs.custom(for: p.id) != nil) { c in
                    ShortcutPrefs.setCustom(c, for: p.id)
                    state.registerHotkeys()
                }
            }
            if !p.isPrimary && (draft.name != p.name || draft.colorHex != p.colorHex) {
                Text(L("Changer le nom ou la couleur reconstruit la copie (quelques secondes, elle doit être fermée).",
                       "Changing the name or colour rebuilds the copy (a few seconds; it must be closed)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let i = state.index(of: p), i > 0 {
                    Button(L("Monter", "Move up")) { state.move(from: IndexSet(integer: i), to: i - 1) }.buttonStyle(.soft)
                }
                Spacer()
                Button(L("Enregistrer", "Save")) { state.update(draft) }
                    .buttonStyle(.primaryAction)
                    .disabled(draft == p || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .card()
    }

    private func copyCard(_ p: Profile) -> some View {
        let main = Paths.version(ofApp: Paths.mainClaude) ?? "?"
        let have = Paths.version(ofApp: p.appURL)
        return VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: L("Copie de l’app", "App copy"))
            HStack {
                StatusDot(color: have == main ? Theme.ok : Theme.warn)
                Text(have.map { "Claude \($0)" } ?? L("Introuvable", "Missing")).font(.callout)
                if have != main { Text(L("· Claude est en \(main)", "· Claude is \(main)")).font(.callout).foregroundStyle(.secondary) }
            }
            Text(p.appPath).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            HStack {
                Button(L("Reconstruire", "Rebuild")) { Task { await state.rebuild(p) } }
                    .buttonStyle(.soft).disabled(state.busy[p.id] != nil)
                Button(L("Afficher dans le Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([p.appURL]) }
                    .buttonStyle(.soft)
                Spacer()
                Button(L("Supprimer…", "Remove…")) { confirmRemove = true }.buttonStyle(.soft(Theme.danger))
            }
        }
        .card()
    }

    private func perform(_ p: Profile, _ work: () throws -> Void) {
        state.refreshRunning()
        guard !state.running.contains(p.id) else {
            extMessage = L("Quitte d’abord Claude \(p.name), puis réessaie.", "Quit Claude \(p.name) first, then try again.")
            return
        }
        do { try work(); extMessage = L("Fait. Ouvre \(p.name) pour finir la configuration.", "Done. Open \(p.name) to finish setting it up.") }
        catch { extMessage = L("Échec : ", "Failed: ") + error.localizedDescription }
        refresh += 1
    }
}

// MARK: - Connectors & MCP (every account side by side)

struct ConnectorsPage: View {
    @EnvironmentObject var state: AppState
    @State private var refresh = 0
    @State private var message: String?

    var body: some View {
        let installed = Dictionary(uniqueKeysWithValues: state.profiles.map { ($0.id, Extensions.installed(in: $0.dataDir)) })
        let allExt = installed.values.reduce(Set<String>()) { $0.union($1) }.sorted()
        let servers = Dictionary(uniqueKeysWithValues: state.profiles.map { ($0.id, Extensions.localServers(in: $0.dataDir)) })
        let allServers = servers.values.reduce(Set<String>()) { $0.union($1.keys) }.sorted()

        Page {
            PageHeader(title: L("Connecteurs et MCP", "Connectors & MCP"),
                       subtitle: L("Ce que chaque compte a sur ce Mac.", "What each account has on this Mac."))

            VStack(alignment: .leading, spacing: 12) {
                CardTitle(text: L("Extensions", "Extensions"))
                if allExt.isEmpty {
                    Text(L("Aucune extension installée.", "No extensions installed.")).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                        header
                        Divider()
                        ForEach(allExt, id: \.self) { ext in
                            GridRow {
                                Text(ext).lineLimit(1)
                                ForEach(state.profiles) { p in extCell(ext, p, installed) }
                            }
                        }
                    }
                }
                Text(message ?? L("Les changements ne marchent que sur un compte fermé. Les réglages (clés, dossiers) ne sont jamais copiés.",
                                  "Changes only work on a closed account. Settings (keys, folders) are never copied."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .id(refresh)
            .card()

            VStack(alignment: .leading, spacing: 12) {
                CardTitle(text: L("Serveurs MCP locaux", "Local MCP servers"))
                if allServers.isEmpty {
                    Text(L("Aucun serveur MCP local.", "No local MCP servers.")).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                        header
                        Divider()
                        ForEach(allServers, id: \.self) { name in
                            GridRow {
                                Text(name).lineLimit(1)
                                ForEach(state.profiles) { p in
                                    if let how = servers[p.id]?[name] {
                                        Label(how, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.ok).lineLimit(1)
                                    } else {
                                        Text("—").foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                Text(L("Lus dans claude_desktop_config.json. Affichés seulement : leurs réglages contiennent souvent des clés.",
                       "Read from claude_desktop_config.json. Shown only: their settings often hold keys."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()

            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "cloud").foregroundStyle(Theme.accent).font(.title3)
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Connecteurs claude.ai", "claude.ai connectors")).font(.headline)
                    Text(L("Gmail, Notion, Linear… sont liés au compte Claude et ne sont pas lisibles depuis ce Mac. Ouvre le compte pour les voir.",
                           "Gmail, Notion, Linear… belong to the Claude account and can’t be read from this Mac. Open the account to see them."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        ForEach(state.profiles) { p in
                            Button { state.open(p) } label: {
                                HStack(spacing: 6) { AccountBadge(profile: p, size: 16); Text(p.name) }
                            }
                            .buttonStyle(.soft)
                        }
                    }
                }
            }
            .card()
        }
    }

    private var header: some View {
        GridRow {
            Text("").gridColumnAlignment(.leading)
            ForEach(state.profiles) { p in
                HStack(spacing: 6) { AccountBadge(profile: p, size: 16); Text(p.name).font(.caption.bold()) }
            }
        }
    }

    @ViewBuilder
    private func extCell(_ ext: String, _ p: Profile, _ installed: [String: Set<String>]) -> some View {
        if installed[p.id]?.contains(ext) ?? false {
            Menu(L("Installée", "Installed")) {
                Button(L("Retirer de \(p.name)", "Remove from \(p.name)"), role: .destructive) {
                    perform(p) { try Extensions.remove(ext, from: p.dataDir) }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().foregroundStyle(Theme.ok)
        } else if let source = state.profiles.first(where: { installed[$0.id]?.contains(ext) ?? false }) {
            Button(L("Installer", "Install")) { perform(p) { try Extensions.copy(ext, from: source.dataDir, to: p.dataDir) } }
                .buttonStyle(.link)
        }
    }

    private func perform(_ p: Profile, _ work: () throws -> Void) {
        state.refreshRunning()
        guard !state.running.contains(p.id) else {
            message = L("Quitte d’abord Claude \(p.name), puis réessaie.", "Quit Claude \(p.name) first, then try again.")
            return
        }
        do { try work(); message = L("Fait. Ouvre \(p.name) pour finir la configuration.", "Done. Open \(p.name) to finish setting it up.") }
        catch { message = L("Échec : ", "Failed: ") + error.localizedDescription }
        refresh += 1
    }
}

// MARK: - Usage

struct UsagePage: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Page {
            PageHeader(title: L("Utilisation", "Usage"),
                       subtitle: L("Lue dans l’historique que Claude garde pour chaque compte. Approximative, mise à jour quand le compte est ouvert.",
                                   "Read from the history Claude keeps for each account. Approximate, updated while the account is open."))
            ForEach(state.profiles) { p in
                let u = state.usage[p.id]
                HStack(spacing: 18) {
                    AccountBadge(profile: p, size: 36)
                    Text(p.name).font(.headline).frame(width: 120, alignment: .leading)
                    UsageMeter(label: L("5 heures", "5-hour"), value: u?.fiveHour, tint: p.color)
                    UsageMeter(label: L("Semaine", "Week"), value: u?.week, tint: p.color)
                }
                .card()
                .onTapGesture { state.route = .account(p.id) }
            }
            VStack(alignment: .leading, spacing: 10) {
                Toggle(L("Me prévenir à 90 % et 100 % d’une limite (son à 100 % seulement)",
                         "Warn me at 90% and 100% of a limit (sound at 100% only)"), isOn: $state.usageAlerts)
                Toggle(L("Barre des menus compacte (icône seule)", "Compact menu bar (icon only)"), isOn: $state.compactMenuBar)
            }
            .card()
        }
    }
}

// MARK: - Notifications

struct NotificationsPage: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Page {
            PageHeader(title: "Notifications",
                       subtitle: L("Les tâches des chats et de Cowork préviennent déjà depuis chaque copie. Ici : Claude Code et les limites.",
                                   "Chat and Cowork tasks already notify from each copy. Here: Claude Code and limits."))
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(text: L("Tâches Claude Code", "Claude Code tasks"))
                ForEach(state.profiles) { p in
                    Toggle(isOn: Binding(get: { p.notifyTasks }, set: { var q = p; q.notifyTasks = $0; state.update(q) })) {
                        HStack(spacing: 10) {
                            AccountBadge(profile: p, size: 22)
                            Text(p.name)
                            if p.codeDir == nil { Text(L("(pas de Claude Code)", "(no Claude Code)")).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(p.codeDir == nil)
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: L("Limites", "Limits"))
                Toggle(L("Me prévenir à 90 % et 100 % d’une limite", "Warn me at 90% and 100% of a limit"), isOn: $state.usageAlerts)
            }
            .card()
            Button(L("Ouvrir les réglages de notification de macOS", "Open macOS notification settings")) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            }
            .buttonStyle(.soft)
        }
    }
}

// MARK: - Adding an account

struct AddAccountSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var form = NewAccountForm()
    @State private var stage: CreationStage?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("Ajouter un compte", "Add an account")).font(.system(size: 22, weight: .heavy))
            if let stage {
                CreationProgressView(name: form.name, colorHex: form.colorHex, stage: stage)
                HStack {
                    Spacer()
                    if case .failed = stage {
                        Button(L("Retour", "Back")) { self.stage = nil }.buttonStyle(.soft)
                    }
                    Button(stage == .signedIn ? L("Terminé", "Done") : L("Fermer", "Close")) { dismiss() }
                        .buttonStyle(.primaryAction)
                }
            } else {
                NewAccountFormView(form: $form)
                HStack {
                    Spacer()
                    Button(L("Annuler", "Cancel")) { dismiss() }.buttonStyle(.soft).keyboardShortcut(.cancelAction)
                    Button(L("Créer", "Create")) { create() }
                        .buttonStyle(.primaryAction).keyboardShortcut(.defaultAction)
                        .disabled(form.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(26)
        .frame(width: 520)
    }

    private func create() {
        stage = .copying
        let f = form
        Task {
            _ = await state.addProfile(name: f.name, colorHex: f.colorHex, withCode: f.withCode,
                                       openAtLogin: f.openAtLogin, notifyTasks: f.notify) { s in
                if s.rank >= (stage?.rank ?? -1) || s.rank < 0 { stage = s }
            }
        }
    }
}

struct NewAccountForm {
    var name = ""
    var colorHex = "#2F5BD3"
    var withCode = true
    var notify = true
    var openAtLogin = false
}

struct NewAccountFormView: View {
    @Binding var form: NewAccountForm

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Nom", "Name")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextField(L("Travail, Client…", "Work, Client…"), text: $form.name)
                        .textFieldStyle(.roundedBorder).font(.title3)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Couleur", "Colour")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ColorSwatches(selection: $form.colorHex)
                }
                Toggle(L("Profil Claude Code séparé", "Separate Claude Code profile"), isOn: $form.withCode)
                Toggle(L("Me prévenir quand une tâche Code finit", "Notify me when a Code task finishes"), isOn: $form.notify)
                    .disabled(!form.withCode)
                Toggle(L("Ouvrir à la connexion au Mac", "Open when I log in"), isOn: $form.openAtLogin)
            }
            VStack(spacing: 8) {
                DockIconPreview(name: form.name, colorHex: form.colorHex)
                Text(L("Dans le Dock", "In the Dock")).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 120)
        }
    }
}

/// Claude's icon with the account badge in the corner, as the copy will look in the Dock.
struct DockIconPreview: View {
    let name: String
    let colorHex: String

    var body: some View {
        let p = Profile(id: "preview", name: name.isEmpty ? "?" : name, colorHex: colorHex, isPrimary: false,
                        bundleID: "", appPath: "", dataDir: "", codeDir: nil, openAtLogin: false, notifyTasks: false)
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Paths.mainClaude.path))
                .resizable().frame(width: 84, height: 84)
            AccountBadge(profile: p, size: 34)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white, lineWidth: 2))
                .offset(x: 4, y: 4)
        }
        .padding(8)
        .animation(.spring(response: 0.3), value: colorHex)
        .accessibilityHidden(true)
    }
}

/// The live steps while a copy is made, then waiting for the user to sign in.
struct CreationProgressView: View {
    let name: String
    let colorHex: String
    let stage: CreationStage

    private var steps: [(CreationStage, String, String)] {
        [(.copying, L("Copie de Claude", "Copying Claude"), L("Clone APFS, presque instantané", "APFS clone, almost instant")),
         (.signing, L("Identité propre et signature", "Own identity and signature"), L("Son propre Dock, ses propres réglages", "Its own Dock icon and settings")),
         (.opening, L("Ouverture de \(name)", "Opening \(name)"), L("Le prochain lien de connexion ira à cette copie", "The next sign-in link goes to this copy")),
         (.waitingSignIn, L("Connecte-toi dans la fenêtre Claude", "Sign in in the Claude window"), L("Choisis le compte voulu sur claude.ai", "Pick the right account on claude.ai")),
         (.signedIn, L("Connecté", "Signed in"), L("Ce compte est prêt", "This account is ready"))]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    row(step.0, step.1, step.2)
                }
                if case .failed(let msg) = stage {
                    Label(msg, systemImage: "xmark.octagon.fill")
                        .font(.callout).foregroundStyle(Theme.danger).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            DockIconPreview(name: name, colorHex: colorHex)
        }
    }

    private func row(_ s: CreationStage, _ title: String, _ detail: String) -> some View {
        let done = stage.rank > s.rank || stage == .signedIn
        let current = stage == s && stage != .signedIn
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                if done {
                    Circle().fill(Theme.ok)
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                } else if current {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1.5)
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(current ? .bold : .semibold))
                    .foregroundStyle(done || current ? .primary : .secondary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
