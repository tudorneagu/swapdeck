import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var profiles: [Profile] = []
    @Published var running: Set<String> = []
    @Published var usage: [String: UsageReading] = [:]
    @Published var busy: [String: String] = [:]          // profile id -> "Creating…" etc.
    @Published var lastEvent: TaskEvent?
    @Published var unseenEvent = false
    @Published var health = HealthReport()
    @Published var lastActiveID: String?
    @Published var lastError: String?
    @Published var pendingRefresh: Set<String> = []
    @Published var route: Route = .accounts
    @Published var windowRequest = 0
    @Published var showAddSheet = false
    @Published var hotkeyFailures: Set<String> = []

    @Published var compactMenuBar = Pref.bool("compactMenuBar", false) { didSet { Pref.set("compactMenuBar", compactMenuBar) } }
    @Published var usageAlerts = Pref.bool("usageAlerts", true) { didSet { Pref.set("usageAlerts", usageAlerts) } }
    @Published var autoRebuild = Pref.bool("autoRebuild", true) { didSet { Pref.set("autoRebuild", autoRebuild) } }

    private let store = ProfileStore()
    private var pinnedTargetID: String?
    private var pinnedUntil: Date?
    private var alerted: [String: Int] = [:]               // "<profile>.<metric>" -> highest level alerted
    private var recentForwards: [String: Date] = [:]
    private var timers: [Timer] = []
    private var started = false

    // MARK: Lookup

    func profile(_ id: String?) -> Profile? { profiles.first { $0.id == id } }
    var primary: Profile? { profiles.first { $0.isPrimary } }
    var frontProfile: Profile? { profile(lastActiveID) ?? primary }

    func index(of p: Profile) -> Int? { profiles.firstIndex { $0.id == p.id } }

    // MARK: Startup

    func start() {
        guard !started else { return }
        started = true
        try? FileManager.default.createDirectory(at: Paths.profileData, withIntermediateDirectories: true)
        profiles = store.load()
        if profiles.contains(where: { !$0.isPrimary }) && UserDefaults.standard.object(forKey: "onboarded") == nil {
            UserDefaults.standard.set(true, forKey: "onboarded")
        }
        bootstrapPrimary()

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in self?.appLaunched(bundleID: id) }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in self?.appTerminated(bundleID: id) }
        }
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in self?.appActivated(bundleID: id) }
        }

        HotKeys.shared.handler = { [weak self] action in
            Task { @MainActor in
                guard let self else { return }
                switch action {
                case .account(let i): if i < self.profiles.count { self.open(self.profiles[i]) }
                case .openMain: self.showWindow()
                case .next: self.openNext()
                }
            }
        }
        registerHotkeys()
        applyDockPolicy()
        Notifier.requestPermission()
        LinkBroker.claim()

        refreshRunning()
        refreshUsage()
        runHealthCheck()
        checkVersions()
        openLoginProfiles()

        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshUsage()
                self?.refreshRunning()
            }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkVersions()
                self?.runHealthCheck()
            }
        })
    }

    private func bootstrapPrimary() {
        let mainID = Paths.bundleID(ofApp: Paths.mainClaude) ?? "com.anthropic.claudefordesktop"
        if let i = profiles.firstIndex(where: { $0.isPrimary }) {
            profiles[i].bundleID = mainID
        } else {
            let p = Profile(
                id: "personal", name: "Personal", colorHex: "#D9774C", isPrimary: true,
                bundleID: mainID, appPath: Paths.mainClaude.path, dataDir: Paths.mainData.path,
                codeDir: Paths.home.appendingPathComponent(".claude").path,
                openAtLogin: false, notifyTasks: false, builtVersion: nil)
            profiles.insert(p, at: 0)
        }
        save()
    }

    private func save() {
        store.save(profiles)
        ClaudeCode.writeAliases(profiles)
    }

    private func openLoginProfiles() {
        // Only right after the Mac starts, so quitting and reopening the switcher doesn't relaunch things.
        guard ProcessInfo.processInfo.systemUptime < 600 else { return }
        for p in profiles where p.openAtLogin && !running.contains(p.id) { open(p, activate: false) }
    }

    // MARK: Workspace events

    private func profileID(forBundle id: String?) -> String? {
        guard let id else { return nil }
        return profiles.first { $0.bundleID.lowercased() == id.lowercased() }?.id
    }

    private func appLaunched(bundleID: String?) {
        guard let pid = profileID(forBundle: bundleID) else { return }
        running.insert(pid)
        LinkBroker.scheduleReclaim()
        if profile(pid)?.isPrimary == true { checkVersions() }   // Claude may have just updated itself
    }

    private func appTerminated(bundleID: String?) {
        guard let pid = profileID(forBundle: bundleID) else { return }
        running.remove(pid)
        if pendingRefresh.contains(pid), let p = profile(pid) {
            Task { await self.rebuild(p) }
        }
    }

    private func appActivated(bundleID: String?) {
        guard let pid = profileID(forBundle: bundleID) else { return }
        lastActiveID = pid
    }

    func refreshRunning() {
        running = Set(profiles.filter {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty
        }.map(\.id))
    }

    // MARK: Opening profiles

    func open(_ p: Profile, activate: Bool = true) {
        if busy[p.id] != nil { return }
        if pendingRefresh.contains(p.id) && !running.contains(p.id) {
            Task {
                await self.rebuild(p)
                self.launch(p, activate: activate)
            }
            return
        }
        launch(p, activate: activate)
    }

    private func launch(_ p: Profile, activate: Bool) {
        guard FileManager.default.fileExists(atPath: p.appPath) else {
            lastError = L("\(p.name) : app introuvable (\(p.appPath)). Reconstruis la copie depuis sa page.",
                          "\(p.name): app not found at \(p.appPath). Rebuild the copy from its page.")
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = activate
        NSWorkspace.shared.openApplication(at: p.appURL, configuration: cfg) { _, error in
            if let error {
                // The alert only shows LaunchServices' generic text ("miscellaneous error"):
                // keep the codes and the underlying cause in the log, where they can be read.
                let ns = error as NSError
                var detail = "\(ns.domain) \(ns.code)"
                if let under = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
                    detail += " ← \(under.domain) \(under.code): \(under.localizedDescription)"
                }
                Log.write("launch failed: \(p.name) at \(p.appPath): \(detail)")
                Task { @MainActor in self.lastError = "\(p.name): \(error.localizedDescription)" }
            }
        }
        if activate { lastActiveID = p.id }
    }

    /// Send the next sign-in link (for 2 minutes) to this profile, and bring it to the front.
    func safeSignIn(_ p: Profile) {
        let until = Date().addingTimeInterval(120)
        pinnedTargetID = p.id
        pinnedUntil = until
        LinkBroker.pinnedUntil = until
        LinkBroker.claim()
        LinkBroker.scheduleReclaim()   // the copy we open re-claims claude:// as it starts
        open(p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 121) { [weak self] in
            // Pin expired unused: give links back if routing is off.
            guard let self, self.pinnedUntil == until else { return }
            self.endPin()
        }
    }

    /// Clears the pin and, when routing is off, hands links back to the main Claude app.
    private func endPin() {
        pinnedTargetID = nil
        pinnedUntil = nil
        LinkBroker.pinnedUntil = nil
        if !LinkBroker.active, let main = primary { LinkBroker.release(to: main.bundleID) }
    }

    /// Signed in = Claude has recorded an account in that profile's data folder.
    func isSignedIn(_ p: Profile) -> Bool {
        AccountReader.accountID(dataDir: p.dataDir) != nil
    }

    /// Opens the profile's copy on Claude's sign-in page, with the sign-in link pinned to it.
    func signIn(_ p: Profile) { safeSignIn(p) }

    /// Called once, from the welcome screen.
    func finishOnboarding(routeLinks: Bool) {
        UserDefaults.standard.set(true, forKey: "onboarded")
        setBroker(routeLinks)
        route = .accounts
    }

    // MARK: Window and navigation

    /// Brings the main window forward (the menu bar label view does the actual opening).
    func showWindow(_ r: Route? = nil) {
        if let r { route = r }
        windowRequest += 1
        NSApp.activate(ignoringOtherApps: true)
    }

    func openNext() {
        guard !profiles.isEmpty else { return }
        let i = frontProfile.flatMap { index(of: $0) } ?? -1
        open(profiles[(i + 1) % profiles.count])
    }

    func registerHotkeys() {
        hotkeyFailures = HotKeys.shared.register(profiles: profiles)
    }

    func shortcut(for p: Profile) -> KeyCombo? {
        guard let i = index(of: p) else { return nil }
        return ShortcutPrefs.effective(for: p, index: i)
    }

    /// Dock icon and app menu, or menu bar only.
    var showInDock: Bool {
        get { Pref.bool("showInDock", true) }
        set { Pref.set("showInDock", newValue); applyDockPolicy(); objectWillChange.send() }
    }

    func applyDockPolicy() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    var pinnedTarget: Profile? {
        guard let until = pinnedUntil, until > Date() else { return nil }
        return profile(pinnedTargetID)
    }

    // MARK: URLs (claude:// forwarding and our own swapdeck://)

    func handle(url: URL) {
        if let s = url.scheme?.lowercased(), s == "swapdeck" || s == "claudeswitcher" {   // claudeswitcher: hooks from older versions
            handleInternal(url)
            return
        }
        let key = url.absoluteString
        if let last = recentForwards[key], Date().timeIntervalSince(last) < 3 {
            Log.write("dropped repeated link (loop guard): \(url.host ?? "")")
            return
        }
        recentForwards[key] = Date()
        recentForwards = recentForwards.filter { Date().timeIntervalSince($0.value) < 60 }

        guard let target = pinnedTarget ?? frontProfile ?? primary else { return }
        if pinnedTarget != nil { endPin() }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: target.appURL, configuration: cfg) { _, error in
            if let error {
                Task { @MainActor in self.lastError = L("Impossible de passer le lien à \(target.name) : ", "Could not pass the link to \(target.name): ") + error.localizedDescription }
            }
        }
        Log.write("routed \(url.scheme ?? "")://\(url.host ?? "")\(url.path) -> \(target.name)")
        lastActiveID = target.id
    }

    private func handleInternal(_ url: URL) {
        guard let host = url.host, let kind = TaskEvent.Kind(rawValue: host) else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let pid = comps?.queryItems?.first(where: { $0.name == "profile" })?.value,
              let p = profile(pid) else { return }
        lastEvent = TaskEvent(profileID: pid, kind: kind, date: Date())
        unseenEvent = true
        guard p.notifyTasks else { return }
        let body = kind == .finished ? L("Tâche Claude Code terminée", "Claude Code task finished")
                                     : L("Claude Code attend ta réponse", "Claude Code needs your input")
        Notifier.post(id: "task.\(pid).\(Date().timeIntervalSince1970)",
                      title: "Claude · \(p.name)", body: body, sound: true, profileID: pid)
    }

    // MARK: Usage

    func refreshUsage() {
        var next: [String: UsageReading] = [:]
        for p in profiles {
            if let r = UsageReader.read(dataDir: p.dataDir) { next[p.id] = r }
        }
        usage = next
        if usageAlerts { checkUsageAlerts() }
    }

    private func checkUsageAlerts() {
        for p in profiles {
            guard let r = usage[p.id] else { continue }
            for (metric, label, value) in [("fh", L("limite 5 heures", "5-hour limit"), r.fiveHour),
                                           ("sd", L("limite de la semaine", "weekly limit"), r.week)] {
                guard let v = value else { continue }
                let key = "\(p.id).\(metric)"
                if v < 80 { alerted[key] = 0; continue }
                let level = v >= 100 ? 100 : (v >= 90 ? 90 : 0)
                guard level > 0, level > (alerted[key] ?? 0) else { continue }
                alerted[key] = level
                Notifier.post(id: "usage.\(key).\(level)",
                              title: "\(p.name): \(label) at \(Int(v))%", body: "",
                              sound: level >= 100, profileID: nil)
            }
        }
    }

    // MARK: Menu bar text

    var menuText: String {
        guard let p = frontProfile else { return "" }
        if let t = usage[p.id]?.tightest { return "\(p.letter) \(Int(t))%" }
        return p.letter
    }

    var menuDot: NSColor? {
        if unseenEvent { return NSColor(hex: "#2F5BD3") }
        if let p = frontProfile, let t = usage[p.id]?.tightest, t >= 90 { return NSColor(hex: "#E0A100") }
        return nil
    }

    // MARK: Adding, editing, removing

    /// The only place a copy's paths are decided: always inside Swapdeck's own folders.
    static func newProfile(slug: String, name: String, colorHex: String, withCode: Bool,
                           openAtLogin: Bool, notifyTasks: Bool, taken: [Profile] = []) -> Profile {
        let base = "Claude \(name.replacingOccurrences(of: "/", with: "-"))"
        var fileName = "\(base).app"
        var n = 2
        while taken.contains(where: { URL(fileURLWithPath: $0.appPath).lastPathComponent == fileName })
                || FileManager.default.fileExists(atPath: Paths.instancesDir.appendingPathComponent(fileName).path) {
            fileName = "\(base) \(n).app"; n += 1
        }
        return Profile(
            id: slug, name: name, colorHex: colorHex, isPrimary: false,
            bundleID: "com.anthropic.claudefordesktop.switcher.\(slug)",
            appPath: Paths.instancesDir.appendingPathComponent(fileName).path,
            dataDir: Paths.profileData.appendingPathComponent(slug).path,
            codeDir: withCode ? Paths.home.appendingPathComponent(".claude-\(slug)").path : nil,
            openAtLogin: openAtLogin, notifyTasks: notifyTasks,
            builtVersion: nil)
    }

    func addProfile(name: String, colorHex: String, withCode: Bool, openAtLogin: Bool, notifyTasks: Bool,
                    onStage: ((CreationStage) -> Void)? = nil) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { lastError = L("Donne un nom au compte.", "Give the account a name."); return false }
        guard FileManager.default.fileExists(atPath: Paths.mainClaude.path) else {
            lastError = L("Claude n’est pas installé dans /Applications.", "Claude isn't installed in /Applications.")
            return false
        }
        var slug = Paths.slug(clean)
        var n = 2
        while profiles.contains(where: { $0.id == slug }) { slug = "\(Paths.slug(clean))-\(n)"; n += 1 }
        let p = Self.newProfile(slug: slug, name: clean, colorHex: colorHex, withCode: withCode,
                                openAtLogin: openAtLogin, notifyTasks: notifyTasks, taken: profiles)
        profiles.append(p)
        busy[p.id] = L("Création…", "Creating…")
        save()
        onStage?(.copying)

        let existedBefore = FileManager.default.fileExists(atPath: p.appPath)
        let result = await InstanceManager.build(p, refresh: false, onLine: { line in
            let stage: CreationStage? = line.contains("Cloning") ? .copying
                : (line.contains("Stamping") || line.contains("Signing") || line.contains("launcher")) ? .signing : nil
            if let stage { Task { @MainActor in onStage?(stage) } }
        })
        busy[p.id] = nil
        guard result.ok else {
            // A late step may have failed after the copy was put in place: remove it, or the
            // next try with the same name stops at "already exists". Its data folder is kept.
            if !existedBefore, FileManager.default.fileExists(atPath: p.appPath) {
                _ = await InstanceManager.remove(p, purgeData: false)
            }
            profiles.removeAll { $0.id == p.id }
            save()
            let msg = lastLines(result.output)
            lastError = L("Impossible de créer \(clean) : ", "Could not create \(clean): ") + msg
            onStage?(.failed(msg))
            return false
        }
        onStage?(.opening)
        if let i = index(of: p) { profiles[i].builtVersion = Paths.version(ofApp: Paths.mainClaude) }
        if notifyTasks, let code = p.codeDir { try? ClaudeCode.installHooks(codeDir: code, profileID: p.id) }
        save()
        registerHotkeys()
        safeSignIn(p)   // the first sign-in link goes to the new copy
        onStage?(.waitingSignIn)
        Task { @MainActor in
            for _ in 0..<450 {                       // watch for up to 15 minutes
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if self.isSignedIn(p) { onStage?(.signedIn); self.runHealthCheck(); break }
            }
        }
        return true
    }

    /// Saves edits. Name or colour changes need the copy rebuilt (they live in its bundle).
    func update(_ edited: Profile) {
        guard let i = index(of: edited) else { return }
        let old = profiles[i]
        profiles[i] = edited
        save()
        if edited.notifyTasks != old.notifyTasks, let code = edited.codeDir {
            if edited.notifyTasks { try? ClaudeCode.installHooks(codeDir: code, profileID: edited.id) }
            else { try? ClaudeCode.removeHooks(codeDir: code) }
        }
        if !edited.isPrimary && (edited.name != old.name || edited.colorHex != old.colorHex) {
            if running.contains(edited.id) { pendingRefresh.insert(edited.id) }
            else { Task { await self.rebuild(edited) } }
        }
    }

    func remove(_ p: Profile, purgeData: Bool) async {
        guard !p.isPrimary else { return }
        if running.contains(p.id) { lastError = L("Quitte d’abord Claude \(p.name).", "Quit Claude \(p.name) first."); return }
        busy[p.id] = L("Suppression…", "Removing…")
        let result = await InstanceManager.remove(p, purgeData: purgeData)
        busy[p.id] = nil
        guard result.ok else { lastError = L("Impossible de supprimer \(p.name) : ", "Could not remove \(p.name): ") + lastLines(result.output); return }
        if p.notifyTasks, let code = p.codeDir, !purgeData { try? ClaudeCode.removeHooks(codeDir: code) }
        profiles.removeAll { $0.id == p.id }
        save()
        registerHotkeys()
        runHealthCheck()
    }

    func move(from: IndexSet, to: Int) {
        profiles.move(fromOffsets: from, toOffset: to)
        save()
        registerHotkeys()
    }

    // MARK: Keeping copies current

    func checkVersions() {
        guard let mainVersion = Paths.version(ofApp: Paths.mainClaude) else { return }
        for p in profiles where !p.isPrimary {
            let have = Paths.version(ofApp: p.appURL)
            guard have != mainVersion else { pendingRefresh.remove(p.id); continue }
            if running.contains(p.id) || !autoRebuild {
                pendingRefresh.insert(p.id)
            } else {
                Task { await self.rebuild(p) }
            }
        }
    }

    func rebuild(_ p: Profile) async {
        guard !p.isPrimary, busy[p.id] == nil else { return }
        if running.contains(p.id) { pendingRefresh.insert(p.id); return }
        busy[p.id] = L("Mise à jour…", "Updating…")
        let exists = FileManager.default.fileExists(atPath: p.appPath)
        let result = await InstanceManager.build(p, refresh: exists)
        busy[p.id] = nil
        if result.ok {
            pendingRefresh.remove(p.id)
            if let i = index(of: p) { profiles[i].builtVersion = Paths.version(ofApp: Paths.mainClaude) }
            save()
        } else {
            lastError = L("Impossible de mettre à jour \(p.name) : ", "Could not update \(p.name): ") + lastLines(result.output)
        }
    }

    func rebuildAll() {
        for p in profiles where !p.isPrimary { Task { await self.rebuild(p) } }
    }

    // MARK: Health

    func runHealthCheck() {
        var problems: [String] = []
        if LinkBroker.active && !LinkBroker.ownsScheme() {
            LinkBroker.claim()
            if !LinkBroker.ownsScheme() { problems.append(L("Les liens de connexion ne passent pas par Swapdeck (claude:// est pris par une autre app).", "Sign-in links aren't routed (claude:// is owned by another app).")) }
        }
        var seen: [String: String] = [:]
        for p in profiles {
            guard let acct = AccountReader.accountID(dataDir: p.dataDir) else { continue }
            if let other = seen[acct] {
                problems.append(L("\(other) et \(p.name) sont connectés au même compte.", "\(other) and \(p.name) are signed in to the same account."))
            } else {
                seen[acct] = p.name
            }
        }
        for p in profiles where !p.isPrimary && !FileManager.default.fileExists(atPath: p.appPath) && busy[p.id] == nil {
            problems.append(L("Claude \(p.name) est introuvable : reconstruis-le depuis sa page.", "Claude \(p.name) is missing: rebuild it from its page."))
        }
        health = HealthReport(problems: problems, linkTargetName: (pinnedTarget ?? frontProfile)?.name, checked: true)
    }

    // MARK: Settings helpers

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { lastError = L("Ouverture à la connexion : ", "Launch at login: ") + error.localizedDescription }
            objectWillChange.send()
        }
    }

    func setBroker(_ on: Bool) {
        LinkBroker.enabled = on
        if on { LinkBroker.claim() } else if let main = primary { LinkBroker.release(to: main.bundleID) }
        runHealthCheck()
        objectWillChange.send()
    }

    func setHotkeys(_ on: Bool) {
        HotKeys.enabled = on
        registerHotkeys()
        objectWillChange.send()
    }

    // MARK: Uninstall, backup, diagnostics

    /// Hands links back to Claude, removes every copy, alias, hook and the ~/.zshrc line, then quits.
    func uninstallEverything(purgeData: Bool) async {
        if let main = primary { LinkBroker.enabled = false; LinkBroker.release(to: main.bundleID) }
        HotKeys.shared.unregister()
        let copies = profiles.filter { !$0.isPrimary }
        for p in copies {
            NSRunningApplication.runningApplications(withBundleIdentifier: p.bundleID).forEach { $0.terminate() }
        }
        // Copies can take a few seconds to quit (open windows, Claude Code sessions).
        for _ in 0..<40 {
            if copies.allSatisfy({ NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty }) { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        var failed: [String] = []
        for p in profiles {
            if let code = p.codeDir { try? ClaudeCode.removeHooks(codeDir: code) }   // the main profile's too
            guard !p.isPrimary else { continue }
            let result = await InstanceManager.remove(p, purgeData: purgeData)
            if result.ok { profiles.removeAll { $0.id == p.id } } else { failed.append(p.name) }
        }
        guard failed.isEmpty else {
            // Keep the list of what is left so the user can quit those copies and try again.
            save()
            refreshRunning()
            lastError = L("Pas pu supprimer : \(failed.joined(separator: ", ")). Quitte ces copies puis recommence.",
                          "Couldn't remove: \(failed.joined(separator: ", ")). Quit those copies and try again.")
            Log.write("uninstall stopped; still there: \(failed)")
            return
        }
        try? FileManager.default.removeItem(at: Paths.aliasesFile)
        ClaudeCode.removeShellHook()
        try? await SMAppService.mainApp.unregister()
        if purgeData { try? FileManager.default.removeItem(at: Paths.profilesFile) }
        UserDefaults.standard.removeObject(forKey: "onboarded")
        Log.write("uninstalled everything (purgeData: \(purgeData))")
        NSApp.terminate(nil)
    }

    func exportProfiles() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "swapdeck-accounts.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.copyItem(at: Paths.profilesFile, to: url)
        }
        catch { lastError = L("Export impossible : ", "Export failed: ") + error.localizedDescription }
    }

    /// Adds accounts from an exported list that aren't here yet. Their copies are rebuilt.
    func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Profile].self, from: data)
        else { return }
        var added = 0
        for item in list where !item.isPrimary {
            // Paths and ids in the file are not trusted: they are rebuilt from the name.
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let slug = Paths.slug(name.isEmpty ? item.id : name)
            guard !name.isEmpty, profile(slug) == nil else { continue }
            let p = Self.newProfile(slug: slug, name: name, colorHex: item.colorHex,
                                    withCode: item.codeDir != nil, openAtLogin: item.openAtLogin,
                                    notifyTasks: item.notifyTasks, taken: profiles)
            profiles.append(p)
            added += 1
            Task { await self.rebuild(p) }
        }
        save()
        registerHotkeys()
        lastError = L("\(added) compte(s) importé(s).", "\(added) account(s) imported.")
    }

    /// Versions, accounts and recent log lines, without account ids, links or file contents.
    func diagnosticReport() -> String {
        let info = Bundle.main.infoDictionary
        var r = ["Swapdeck \(info?["CFBundleShortVersionString"] as? String ?? "?")",
                 "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                 "Claude \(Paths.version(ofApp: Paths.mainClaude) ?? "?")",
                 "claude:// → \(LinkBroker.handlerName() ?? "?") (routing \(LinkBroker.active ? "on" : "off"))",
                 "Shortcuts: \(HotKeys.enabled ? "on" : "off"), refused: \(hotkeyFailures.sorted().joined(separator: ", "))",
                 ""]
        for p in profiles {
            r.append("- \(p.name)\(p.isPrimary ? " (main)" : ""): signed in \(isSignedIn(p)), running \(running.contains(p.id)), copy \(Paths.version(ofApp: p.appURL) ?? "missing")")
        }
        r += ["", "Health: \(health.problems.isEmpty ? "ok" : health.problems.joined(separator: " | "))", "", "Log (last lines):"]
        let log = (try? String(contentsOf: Log.url, encoding: .utf8)) ?? ""
        r += log.split(separator: "\n").suffix(25).map { line in
            // keep the step, drop link paths and query strings
            line.contains("routed ") ? Substring(line.components(separatedBy: "routed ").first! + "routed a link") : line
        }.map(String.init)
        return r.joined(separator: "\n")
    }

    private func lastLines(_ s: String) -> String {
        s.split(separator: "\n").suffix(3).joined(separator: " · ")
    }
}

enum Pref {
    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }
    static func set(_ key: String, _ value: Bool) { UserDefaults.standard.set(value, forKey: key) }
}

/// Where the main window's sidebar points.
enum Route: Hashable {
    case accounts, connectors, usage, notifications, settings
    case account(String)
}

/// Steps shown while a new account's copy is made.
enum CreationStage: Equatable {
    case copying, signing, opening, waitingSignIn, signedIn
    case failed(String)

    var rank: Int {
        switch self {
        case .copying: return 0
        case .signing: return 1
        case .opening: return 2
        case .waitingSignIn: return 3
        case .signedIn: return 4
        case .failed: return -1
        }
    }
}
