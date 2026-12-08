import SwiftUI

/// The panel under the menu bar icon.
struct PopoverView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Swapdeck").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { show(.settings) } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless)
                    .help(L("Réglages", "Settings"))
                    .accessibilityLabel(L("Réglages", "Settings"))
            }
            .padding(.horizontal, 4)

            if let ev = state.lastEvent, state.unseenEvent || Date().timeIntervalSince(ev.date) < 600,
               let p = state.profile(ev.profileID) {
                HStack(spacing: 10) {
                    Image(systemName: ev.kind == .finished ? "checkmark" : "questionmark")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Circle().fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 1) {
                        (Text(p.name).bold() + Text(" · ") + Text(ev.kind == .finished
                            ? L("tâche Claude Code terminée", "Claude Code task finished")
                            : L("Claude Code attend ta réponse", "Claude Code needs your input")))
                        Text(ev.date, style: .relative).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12))
                    Spacer()
                    Button(L("Ouvrir", "Open")) { state.open(p) }.buttonStyle(.link)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.1)))
            }

            VStack(spacing: 6) {
                ForEach(state.profiles) { PanelAccountRow(profile: $0) }
            }

            if let err = state.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                    Text(err).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { state.lastError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).accessibilityLabel(L("Fermer", "Dismiss"))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.warn.opacity(0.12)))
            }

            HStack(spacing: 8) {
                StatusDot(color: state.health.problems.isEmpty ? Theme.ok : Theme.warn).scaleEffect(0.85)
                Text(healthLine).lineLimit(2)
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .onTapGesture { show(.accounts) }

            Divider().padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 0) {
                PanelButton(title: L("Ouvrir Swapdeck", "Open Swapdeck"), icon: "macwindow",
                            shortcut: ShortcutPrefs.openMain?.label) { show(nil) }
                PanelButton(title: L("Ajouter un compte…", "Add account…"), icon: "plus") {
                    show(.accounts); state.showAddSheet = true
                }
                Menu {
                    ForEach(state.profiles) { p in
                        Button(L("Le prochain lien va à \(p.name)", "Next sign-in goes to \(p.name)")) { state.safeSignIn(p) }
                    }
                } label: {
                    Label(L("Connexion sûre…", "Safe sign-in…"), systemImage: "lock")
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 8).padding(.vertical, 7)
                PanelButton(title: L("Quitter", "Quit"), icon: "power", shortcut: "⌘Q") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 380)
        .onAppear {
            state.unseenEvent = false
            state.refreshRunning()
            state.refreshUsage()
        }
    }

    private var healthLine: String {
        if !state.health.problems.isEmpty { return state.health.problems.joined(separator: " · ") }
        if LinkBroker.active, let name = state.health.linkTargetName ?? state.frontProfile?.name {
            return L("Tout va bien · les liens vont à \(name)", "All good · links go to \(name)")
        }
        return L("Tout va bien", "All good")
    }

    private func show(_ r: Route?) {
        state.showWindow(r)
        openWindow(id: "main")
    }
}

struct PanelAccountRow: View {
    @EnvironmentObject var state: AppState
    let profile: Profile
    @State private var hover = false

    var body: some View {
        let p = profile
        let u = state.usage[p.id]
        let front = state.lastActiveID == p.id && state.running.contains(p.id)
        let (label, value) = tightest(u)
        Button { state.open(p) } label: {
            HStack(spacing: 12) {
                AccountBadge(profile: p, size: 40, dimmed: !state.running.contains(p.id) && !hover)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(p.name).font(.system(size: 14, weight: .bold))
                        Spacer()
                        Text(value.map { "\(Int($0)) %" } ?? "—").font(.system(size: 14, weight: .bold))
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.color.opacity(0.18))
                            Capsule().fill((value ?? 0) >= 90 ? Theme.warn : p.color)
                                .frame(width: g.size.width * CGFloat(min(max((value ?? 0) / 100, 0), 1)))
                        }
                    }
                    .frame(height: 5)
                    HStack {
                        Text(statusText(state, p) + (label.map { " · " + $0 } ?? ""))
                        Spacer()
                        if HotKeys.enabled, let c = state.shortcut(for: p) { Text(c.label) }
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(front || hover ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(front ? p.color : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button(L("Ouvrir", "Open")) { state.open(p) }
            Button(L("Connexion sûre", "Safe sign-in")) { state.safeSignIn(p) }
            Button(L("Détails…", "Details…")) { state.showWindow(.account(p.id)) }
        }
        .accessibilityLabel("\(p.name), \(statusText(state, p))")
    }

    /// The limit closest to running out, with its name.
    private func tightest(_ u: UsageReading?) -> (String?, Double?) {
        guard let u else { return (nil, nil) }
        let five = u.fiveHour ?? -1, week = u.week ?? -1
        if five < 0 && week < 0 { return (nil, nil) }
        return five >= week ? (L("5 heures", "5-hour"), u.fiveHour) : (L("semaine", "week"), u.week)
    }
}

struct PanelButton: View {
    let title: String
    let icon: String
    var shortcut: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                Text(title)
                Spacer()
                if let shortcut { Text(shortcut).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(hover ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
