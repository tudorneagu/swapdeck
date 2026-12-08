import AppKit
import SwiftUI

struct SettingsPage: View {
    @EnvironmentObject var state: AppState

    enum Tab: String, CaseIterable, Identifiable {
        case general, shortcuts, links, copies, terminal, diagnostic
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return L("Général", "General")
            case .shortcuts: return L("Raccourcis", "Shortcuts")
            case .links: return L("Liens", "Links")
            case .copies: return L("Copies", "Copies")
            case .terminal: return L("Terminal", "Terminal")
            case .diagnostic: return L("Diagnostic", "Diagnostics")
            }
        }
    }

    @AppStorage("settingsTab") private var tab: Tab = .general

    var body: some View {
        Page {
            PageHeader(title: L("Réglages", "Settings"))
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.bottom, 4)

            switch tab {
            case .general: GeneralSettings()
            case .shortcuts: ShortcutSettings()
            case .links: LinkSettings()
            case .copies: CopySettings()
            case .terminal: TerminalSettings()
            case .diagnostic: DiagnosticSettings()
            }
        }
    }
}

/// A label with a grey explanation under it, and a control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold))
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.vertical, 4)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject var state: AppState
    @AppStorage("language") private var language = "system"
    @AppStorage("onboarded") private var onboarded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow(title: L("Ouvrir à la connexion au Mac", "Open when I log in")) {
                Toggle("", isOn: $state.launchAtLogin).toggleStyle(.switch).labelsHidden()
            }
            Divider()
            SettingRow(title: L("Afficher dans le Dock", "Show in the Dock"),
                       detail: L("Désactivé : Swapdeck vit seulement dans la barre des menus.",
                                 "Off: Swapdeck lives in the menu bar only.")) {
                Toggle("", isOn: Binding(get: { state.showInDock }, set: { state.showInDock = $0 }))
                    .toggleStyle(.switch).labelsHidden()
            }
            Divider()
            SettingRow(title: L("Barre des menus compacte", "Compact menu bar"),
                       detail: L("L’icône seule, sans le compte ni le pourcentage.", "Icon only, without the account or percentage.")) {
                Toggle("", isOn: $state.compactMenuBar).toggleStyle(.switch).labelsHidden()
            }
            Divider()
            SettingRow(title: L("Langue", "Language")) {
                Picker("", selection: $language) {
                    Text(L("Comme le Mac", "Same as the Mac")).tag("system")
                    Text("Français").tag("fr")
                    Text("English").tag("en")
                }
                .labelsHidden().fixedSize()
            }
        }
        .card()

        SettingRow(title: L("Revoir l’accueil", "Show the welcome again"),
                   detail: L("Tes comptes et réglages sont gardés.", "Your accounts and settings are kept.")) {
            Button(L("Relancer", "Show")) { onboarded = false }.buttonStyle(.soft)
        }
        .card()
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    @EnvironmentObject var state: AppState
    @State private var modifiers = ShortcutPrefs.modifierSet
    @State private var tick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow(title: L("Raccourcis globaux", "Global shortcuts"),
                       detail: L("Marchent partout, sans autorisation d’accessibilité.", "Work everywhere, no Accessibility permission needed.")) {
                Toggle("", isOn: Binding(get: { HotKeys.enabled }, set: { state.setHotkeys($0); tick += 1 }))
                    .toggleStyle(.switch).labelsHidden()
            }
            Divider()
            SettingRow(title: L("Touches pour les numéros", "Keys for the numbers"),
                       detail: L("Chaque compte reçoit ces touches + sa position (1 à 9).", "Each account gets these keys + its position (1 to 9).")) {
                Picker("", selection: $modifiers) {
                    ForEach(ModifierSet.allCases) { Text($0.symbols).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .onChange(of: modifiers) { m in ShortcutPrefs.modifierSet = m; state.registerHotkeys(); tick += 1 }
            }
        }
        .card()
        .disabled(false)

        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: L("Comptes", "Accounts"))
            ForEach(state.profiles) { p in
                HStack(spacing: 12) {
                    AccountBadge(profile: p, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.callout.weight(.semibold))
                        Text(ShortcutPrefs.custom(for: p.id) == nil ? L("Par position", "By position") : L("Personnalisé", "Custom"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ShortcutRecorder(combo: state.shortcut(for: p),
                                     conflict: state.hotkeyFailures.contains("account.\(p.id)"),
                                     allowClear: ShortcutPrefs.custom(for: p.id) != nil) { c in
                        ShortcutPrefs.setCustom(c, for: p.id)
                        state.registerHotkeys(); tick += 1
                    }
                }
                if p.id != state.profiles.last?.id { Divider() }
            }
        }
        .card()
        .opacity(HotKeys.enabled ? 1 : 0.5)

        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: L("Actions", "Actions"))
            HStack {
                Text(L("Ouvrir la fenêtre Swapdeck", "Open the Swapdeck window")).font(.callout)
                Spacer()
                ShortcutRecorder(combo: ShortcutPrefs.openMain, conflict: state.hotkeyFailures.contains("openMain"), allowClear: true) { c in
                    ShortcutPrefs.openMain = c; state.registerHotkeys(); tick += 1
                }
            }
            Divider()
            HStack {
                Text(L("Passer au compte suivant", "Switch to the next account")).font(.callout)
                Spacer()
                ShortcutRecorder(combo: ShortcutPrefs.next, conflict: state.hotkeyFailures.contains("next"), allowClear: true) { c in
                    ShortcutPrefs.next = c; state.registerHotkeys(); tick += 1
                }
            }
        }
        .card()
        .opacity(HotKeys.enabled ? 1 : 0.5)
        .id(tick)

        if !state.hotkeyFailures.isEmpty {
            Label(L("Certains raccourcis sont déjà pris par une autre app ou en double. Choisis-en un autre.",
                    "Some shortcuts are already taken by another app or used twice. Pick another one."),
                  systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(Theme.warn)
        }
    }
}

// MARK: - Links

private struct LinkSettings: View {
    @EnvironmentObject var state: AppState
    @State private var tick = 0

    var body: some View {
        let handler = LinkBroker.handlerName() ?? L("aucune app", "no app")
        let mine = LinkBroker.ownsScheme()
        VStack(alignment: .leading, spacing: 10) {
            SettingRow(title: L("Envoyer les liens de connexion au compte que j’utilisais", "Send sign-in links to the account I was using"),
                       detail: L("Désactivé, les liens claude:// sont rendus à l’app Claude principale.",
                                 "Off, claude:// links are given back to the main Claude app.")) {
                Toggle("", isOn: Binding(get: { LinkBroker.enabled }, set: { state.setBroker($0); tick += 1 }))
                    .toggleStyle(.switch).labelsHidden()
            }
            Divider()
            HStack(spacing: 8) {
                StatusDot(color: mine == LinkBroker.active ? Theme.ok : Theme.warn)
                Text(L("Les liens claude:// s’ouvrent maintenant dans : ", "claude:// links open right now in: ") + handler)
                    .font(.callout)
                Spacer()
                Button(L("Vérifier", "Check")) { state.runHealthCheck(); tick += 1 }.buttonStyle(.soft)
            }
        }
        .card()
        .id(tick)

        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: L("Connexion sûre", "Safe sign-in"))
            Text(L("Envoie le prochain lien de connexion à un compte précis pendant 2 minutes, quel que soit le compte au premier plan.",
                   "Sends the next sign-in link to a chosen account for 2 minutes, whichever account is in front."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                ForEach(state.profiles) { p in
                    Button { state.safeSignIn(p) } label: {
                        HStack(spacing: 6) { AccountBadge(profile: p, size: 16); Text(p.name) }
                    }
                    .buttonStyle(.soft)
                }
            }
        }
        .card()
    }
}

// MARK: - Copies

private struct CopySettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let main = Paths.version(ofApp: Paths.mainClaude) ?? "?"
        SettingRow(title: L("Reconstruire les copies après une mise à jour de Claude", "Rebuild copies after Claude updates"),
                   detail: L("Une copie ouverte est mise à jour quand tu la quittes.", "An open copy is updated when you quit it.")) {
            Toggle("", isOn: $state.autoRebuild).toggleStyle(.switch).labelsHidden()
        }
        .card()

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(text: L("Versions", "Versions"))
                Spacer()
                Text("Claude \(main)").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(state.profiles.filter { !$0.isPrimary }) { p in
                let have = Paths.version(ofApp: p.appURL)
                HStack(spacing: 12) {
                    AccountBadge(profile: p, size: 26)
                    Text(p.name).font(.callout.weight(.semibold))
                    Spacer()
                    if let b = state.busy[p.id] {
                        ProgressView().controlSize(.small); Text(b).font(.caption).foregroundStyle(.secondary)
                    } else {
                        StatusDot(color: have == main ? Theme.ok : Theme.warn)
                        Text(have ?? L("introuvable", "missing")).font(.callout.monospacedDigit())
                        if state.pendingRefresh.contains(p.id) {
                            Text(L("attend sa fermeture", "waiting for it to quit")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button(L("Reconstruire", "Rebuild")) { Task { await state.rebuild(p) } }
                        .buttonStyle(.soft).disabled(state.busy[p.id] != nil)
                }
            }
            if state.profiles.allSatisfy(\.isPrimary) {
                Text(L("Aucune copie pour l’instant.", "No copies yet.")).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L("Tout reconstruire", "Rebuild all")) { state.rebuildAll() }.buttonStyle(.soft)
            }
        }
        .card()
    }
}

// MARK: - Terminal

private struct TerminalSettings: View {
    @EnvironmentObject var state: AppState
    @State private var confirm: Bool?
    @State private var tick = 0

    var body: some View {
        let installed = ClaudeCode.shellHookInstalled()
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: L("Commandes Claude Code", "Claude Code commands"))
            ForEach(state.profiles.filter { $0.codeCommand != nil }) { p in
                HStack(spacing: 10) {
                    AccountBadge(profile: p, size: 22)
                    Text(p.name).font(.callout)
                    Spacer()
                    Text(p.codeCommand!).font(.system(.callout, design: .monospaced))
                }
            }
            Text(L("Définies dans \(Paths.aliasesFile.path.replacingOccurrences(of: Paths.home.path, with: "~")).", "Defined in \(Paths.aliasesFile.path.replacingOccurrences(of: Paths.home.path, with: "~"))."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusDot(color: installed ? Theme.ok : Color.secondary)
                Text(installed ? L("Chargé depuis ~/.zshrc", "Loaded from ~/.zshrc") : L("Pas encore dans ~/.zshrc", "Not in ~/.zshrc yet"))
                    .font(.callout.weight(.semibold))
                Spacer()
                Button(installed ? L("Retirer de ~/.zshrc…", "Remove from ~/.zshrc…") : L("Ajouter à ~/.zshrc…", "Add to ~/.zshrc…")) {
                    confirm = !installed
                }
                .buttonStyle(.soft)
            }
            Text(ClaudeCode.shellLine).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .card()
        .id(tick)
        .confirmationDialog(confirm == true ? L("Ajouter une ligne à ~/.zshrc ?", "Add a line to ~/.zshrc?")
                                            : L("Retirer la ligne de ~/.zshrc ?", "Remove the line from ~/.zshrc?"),
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button(confirm == true ? L("Ajouter", "Add") : L("Retirer", "Remove")) {
                if confirm == true { ClaudeCode.installShellHook() } else { ClaudeCode.removeShellHook() }
                confirm = nil; tick += 1
            }
        } message: {
            Text(L("Seule la ligne marquée « # swapdeck » est concernée. Ouvre un nouveau terminal ensuite.",
                   "Only the line marked “# swapdeck” is touched. Open a new terminal afterwards."))
        }
    }
}

// MARK: - Diagnostics

private struct DiagnosticSettings: View {
    @EnvironmentObject var state: AppState
    @State private var copied = false
    @State private var confirmUninstall = false

    var body: some View {
        let log = ((try? String(contentsOf: Log.url, encoding: .utf8)) ?? "")
            .split(separator: "\n").suffix(14).joined(separator: "\n")

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardTitle(text: L("Journal", "Log"))
                Spacer()
                Button(L("Ouvrir le journal", "Open log")) { NSWorkspace.shared.open(Log.url) }.buttonStyle(.soft)
            }
            ScrollView {
                Text(log.isEmpty ? L("Vide", "Empty") : log)
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(height: 150)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            HStack {
                Button(copied ? L("Rapport copié", "Report copied") : L("Copier un rapport", "Copy a report")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.diagnosticReport(), forType: .string)
                    copied = true
                }
                .buttonStyle(.soft(Theme.accent))
                Text(L("Versions, état et journal, sans identifiants de compte ni liens.", "Versions, status and log, without account ids or links."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()

        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: L("Données", "Data"))
            HStack {
                Button(L("Dossier des données", "Data folder")) { NSWorkspace.shared.open(Paths.support) }.buttonStyle(.soft)
                Button(L("Dossier des copies", "Copies folder")) { NSWorkspace.shared.open(Paths.instancesDir) }.buttonStyle(.soft)
                Spacer()
                Button(L("Exporter les comptes…", "Export accounts…")) { state.exportProfiles() }.buttonStyle(.soft)
                Button(L("Importer…", "Import…")) { state.importProfiles() }.buttonStyle(.soft)
            }
            Text(L("L’export contient la liste des comptes (noms, couleurs, dossiers), pas les connexions.",
                   "The export holds the account list (names, colours, folders), not the sign-ins."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()

        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: L("Tout désinstaller", "Uninstall everything"))
            Text(L("Rend les liens à Claude, supprime les copies, les commandes du terminal (et leur ligne dans ~/.zshrc) et les notifications Claude Code, puis quitte. L’app Claude principale n’est pas touchée.",
                   "Gives links back to Claude, removes the copies, terminal commands (and their ~/.zshrc line) and Claude Code notifications, then quits. The main Claude app is not touched."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Tout désinstaller…", "Uninstall everything…")) { confirmUninstall = true }.buttonStyle(.soft(Theme.danger))
            }
        }
        .card()
        .confirmationDialog(L("Tout désinstaller ?", "Uninstall everything?"), isPresented: $confirmUninstall) {
            Button(L("Supprimer les copies, garder leurs connexions", "Remove copies, keep their sign-ins")) {
                Task { await state.uninstallEverything(purgeData: false) }
            }
            Button(L("Tout supprimer, connexions comprises", "Remove everything, sign-ins included"), role: .destructive) {
                Task { await state.uninstallEverything(purgeData: true) }
            }
        } message: {
            Text(L("Garder les connexions permet de réinstaller sans se reconnecter. Supprimer les données est définitif.",
                   "Keeping sign-ins lets you reinstall without signing in again. Removing the data can’t be undone."))
        }
    }
}
