import AppKit
import SwiftUI

/// First launch: welcome, main account, a second account (made live), links, shortcuts, done.
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("language") private var language = "system"

    private enum Step: Int, CaseIterable { case welcome, main, add, links, shortcuts, done }

    @State private var step: Step = .welcome
    @State private var form = NewAccountForm()
    @State private var stage: CreationStage?
    @State private var routeLinks = true
    @State private var modifiers = ShortcutPrefs.modifierSet
    @State private var launchAtLogin = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $language) {
                    Text("FR").tag("fr")
                    Text("EN").tag("en")
                }
                .pickerStyle(.segmented).frame(width: 96).labelsHidden()
                .accessibilityLabel(L("Langue", "Language"))
                Spacer()
                if step != .welcome { dots }
                Spacer()
                Color.clear.frame(width: 96, height: 1)
            }
            .padding(.horizontal, 26).padding(.top, 18)

            Group {
                switch step {
                case .welcome: welcome
                case .main: mainAccount
                case .add: addAccount
                case .links: links
                case .shortcuts: shortcuts
                case .done: done
                }
            }
            .frame(maxWidth: 640, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))

            if step != .welcome { footer }
        }
        .frame(minWidth: 820, minHeight: 600)
        .background(
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                RadialGradient(colors: [Color(hex: "#D9774C").opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
                RadialGradient(colors: [Theme.accent.opacity(0.16), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 560)
            }
            .ignoresSafeArea()
        )
        .onAppear { if language == "system" { language = Lang.isFrench ? "fr" : "en" } }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(nsImage: Glyph.large()).accessibilityHidden(true)
            Text(L("Tous tes comptes Claude,\nchacun dans sa fenêtre.", "All your Claude accounts,\neach in its own window."))
                .font(.system(size: 38, weight: .heavy)).tracking(-0.8).multilineTextAlignment(.center)
            Text(L("Swapdeck crée une copie de Claude par compte, avec sa propre connexion, son icône dans le Dock et un raccourci. Les liens de connexion vont au bon compte.",
                   "Swapdeck makes one copy of Claude per account, with its own sign-in, Dock icon and shortcut. Sign-in links reach the right account."))
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(L("Commencer", "Get started")) { go(.main) }
                .buttonStyle(.primaryAction).controlSize(.large).keyboardShortcut(.defaultAction)
                .padding(.top, 8)
            Spacer()
        }
    }

    private var mainAccount: some View {
        let main = state.primary
        let signed = main.map { state.isSignedIn($0) } ?? false
        return stepLayout(L("Ton compte principal", "Your main account"),
                          L("C’est l’app Claude que tu as déjà. Rien n’y est modifié.",
                            "This is the Claude app you already have. Nothing in it is changed.")) {
            if let main {
                HStack(spacing: 16) {
                    AccountBadge(profile: main, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(main.name).font(.title2.bold())
                        HStack(spacing: 6) {
                            StatusDot(color: signed ? Theme.ok : Theme.warn)
                            Text(signed ? L("Connecté", "Signed in") : L("Pas encore connecté", "Not signed in yet"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !signed { Button(L("Ouvrir Claude", "Open Claude")) { state.open(main) }.buttonStyle(.soft(Theme.accent)) }
                }
                .card()
                Text(L("Tu pourras renommer ce compte et changer sa couleur plus tard.", "You can rename it and change its colour later."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Label(L("Claude n’est pas installé dans /Applications.", "Claude isn’t installed in /Applications."),
                      systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warn)
            }
        }
    }

    private var addAccount: some View {
        stepLayout(L("Ajoute un deuxième compte", "Add a second account"),
                   L("Pour le travail, un client… Tu pourras en ajouter d’autres plus tard.",
                     "For work, a client… You can add more later.")) {
            if let stage {
                CreationProgressView(name: form.name, colorHex: form.colorHex, stage: stage).card(padding: 22)
                if stage == .waitingSignIn {
                    Text(L("Tu peux continuer pendant que tu te connectes : la copie restera ouverte.",
                           "You can carry on while you sign in: the copy stays open."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                NewAccountFormView(form: $form).card(padding: 22)
            }
        }
    }

    private var links: some View {
        stepLayout(L("Les liens de connexion", "Sign-in links"),
                   L("Quand tu te connectes à Claude ou à un connecteur, le navigateur renvoie un lien claude://. Qui doit le recevoir ?",
                     "When you sign in to Claude or a connector, the browser sends back a claude:// link. Who should get it?")) {
            HStack(spacing: 14) {
                choice(selected: routeLinks, icon: "arrow.triangle.branch",
                       title: L("Le compte que j’utilisais", "The account I was using"),
                       detail: L("Recommandé. Swapdeck reçoit le lien et le passe au bon compte.",
                                 "Recommended. Swapdeck receives the link and hands it to the right account.")) { routeLinks = true }
                choice(selected: !routeLinks, icon: "app",
                       title: L("Toujours l’app principale", "Always the main app"),
                       detail: L("Comme avant. Utilise « Connexion sûre » pour les autres comptes.",
                                 "As before. Use “Safe sign-in” for the other accounts.")) { routeLinks = false }
            }
            Text(L("Modifiable à tout moment dans Réglages › Liens. Désactiver rend les liens à Claude.",
                   "Change it any time in Settings › Links. Turning it off gives the links back to Claude."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var shortcuts: some View {
        stepLayout(L("Un raccourci par compte", "One shortcut per account"),
                   L("Fonctionne partout, même quand Swapdeck est caché.", "Works everywhere, even when Swapdeck is hidden.")) {
            Picker(L("Touches", "Keys"), selection: $modifiers) {
                ForEach(ModifierSet.allCases) { m in Text(m.symbols + " 1…9").tag(m) }
            }
            .pickerStyle(.segmented)
            .onChange(of: modifiers) { m in ShortcutPrefs.modifierSet = m; state.registerHotkeys() }
            VStack(spacing: 10) {
                ForEach(Array(state.profiles.prefix(9).enumerated()), id: \.element.id) { i, p in
                    HStack(spacing: 12) {
                        AccountBadge(profile: p, size: 30)
                        Text(p.name).font(.headline)
                        Spacer()
                        KeyComboView(combo: KeyCombo(keyCode: KeyCombo.digitCodes[i], mods: modifiers.carbon))
                    }
                }
                Divider()
                HStack {
                    Image(systemName: "macwindow").frame(width: 30)
                    Text(L("Ouvrir Swapdeck", "Open Swapdeck"))
                    Spacer()
                    KeyComboView(combo: ShortcutPrefs.openMain)
                }
            }
            .card()
            Text(L("Tu peux choisir n’importe quelle touche pour chaque compte dans Réglages › Raccourcis.",
                   "Pick any key for each account in Settings › Shortcuts."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var done: some View {
        VStack(spacing: 20) {
            Spacer()
            HStack(spacing: -10) {
                ForEach(state.profiles.prefix(5)) { AccountBadge(profile: $0, size: 64) }
            }
            Text(L("C’est prêt.", "You’re all set.")).font(.system(size: 38, weight: .heavy))
            Text(L("Retrouve tes comptes dans la barre des menus, le Dock, ou avec leurs raccourcis.",
                   "Find your accounts in the menu bar, the Dock, or with their shortcuts."))
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Toggle(L("Ouvrir Swapdeck à la connexion au Mac", "Open Swapdeck when I log in"), isOn: $launchAtLogin)
                .toggleStyle(.switch).padding(.top, 6)
            Spacer()
        }
    }

    // MARK: Pieces

    private func stepLayout<C: View>(_ title: String, _ subtitle: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 20)
            Text(title).font(.system(size: 30, weight: .heavy)).tracking(-0.5)
            Text(subtitle).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content()
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(selected: Bool, icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Theme.accent : .secondary).font(.title3)
                }
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .card()
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(Step.allCases.dropFirst(), id: \.rawValue) { s in
                Capsule().fill(s == step ? Theme.accent : Color.primary.opacity(s.rawValue < step.rawValue ? 0.35 : 0.12))
                    .frame(width: s == step ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.3), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Étape \(step.rawValue) sur 5", "Step \(step.rawValue) of 5"))
    }

    private var footer: some View {
        HStack {
            Button(L("Retour", "Back")) { go(Step(rawValue: step.rawValue - 1) ?? .welcome) }
                .buttonStyle(.soft)
                .disabled(stage != nil && step == .add && stage != .signedIn && !isFailed)
            Spacer()
            if step == .add && stage == nil {
                Button(L("Plus tard", "Later")) { go(.links) }.buttonStyle(.soft)
            }
            Button(primaryLabel) { primary() }
                .buttonStyle(.primaryAction).keyboardShortcut(.defaultAction)
                .disabled(primaryDisabled)
        }
        .padding(.horizontal, 26).padding(.vertical, 18)
        .background(.bar)
    }

    private var isFailed: Bool { if case .failed = stage { return true } else { return false } }

    private var primaryLabel: String {
        switch step {
        case .add where stage == nil: return L("Créer", "Create")
        case .add where isFailed: return L("Réessayer", "Try again")
        case .done: return L("Ouvrir Swapdeck", "Open Swapdeck")
        default: return L("Continuer", "Continue")
        }
    }

    private var primaryDisabled: Bool {
        guard step == .add else { return false }
        if stage == nil { return form.name.trimmingCharacters(in: .whitespaces).isEmpty }
        return (stage?.rank ?? 0) < CreationStage.waitingSignIn.rank && !isFailed
    }

    private func primary() {
        switch step {
        case .add:
            if stage == nil || isFailed { create() } else { go(.links) }
        case .links:
            go(.shortcuts)
        case .shortcuts:
            ShortcutPrefs.modifierSet = modifiers
            state.registerHotkeys()
            go(.done)
        case .done:
            if launchAtLogin { state.launchAtLogin = true }
            withAnimation { state.finishOnboarding(routeLinks: routeLinks) }
        default:
            go(Step(rawValue: step.rawValue + 1) ?? .done)
        }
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

    private func go(_ s: Step) { withAnimation(.easeOut(duration: 0.25)) { step = s } }
}
