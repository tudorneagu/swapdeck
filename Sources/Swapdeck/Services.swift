import AppKit
import Carbon
import CoreServices
import UserNotifications

// MARK: - Link broker

/// Owns claude:// so sign-in and MCP OAuth callbacks reach the profile you were using.
/// Every Claude copy re-claims the scheme when it launches, so we take it back in a short
/// burst after each launch (idea and timings from TrackMyUsage's findings, Apache-2.0).
enum LinkBroker {
    static let schemes = ["claude", "msauth.com.anthropic.claudefordesktop"]

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "brokerEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "brokerEnabled") }
    }

    /// Links are only taken over once the user has been through the welcome screen and kept it on.
    static var active: Bool { enabled && UserDefaults.standard.bool(forKey: "onboarded") }

    /// Set while a "Safe sign-in" pin is waiting: links are taken over for it even when
    /// routing is off (or during onboarding), then handed back.
    static var pinnedUntil: Date?
    static var pinActive: Bool { pinnedUntil.map { $0 > Date() } ?? false }
    static var shouldOwn: Bool { active || pinActive }

    static func currentHandler(_ scheme: String) -> String? {
        guard let cf = LSCopyDefaultHandlerForURLScheme(scheme as CFString)?.takeRetainedValue() else { return nil }
        return cf as String
    }

    static func ownsScheme() -> Bool {
        guard let me = Bundle.main.bundleIdentifier else { return false }
        return currentHandler("claude")?.lowercased() == me.lowercased()
    }

    static func claim() {
        guard shouldOwn, let me = Bundle.main.bundleIdentifier else { return }
        for s in schemes where currentHandler(s)?.lowercased() != me.lowercased() {
            LSSetDefaultHandlerForURLScheme(s as CFString, me as CFString)
        }
    }

    /// Hands the schemes back to the main Claude app (used when the broker is switched off).
    static func release(to bundleID: String) {
        for s in schemes { LSSetDefaultHandlerForURLScheme(s as CFString, bundleID as CFString) }
    }

    static func scheduleReclaim() {
        for delay in [1.0, 3, 6, 10, 15, 22, 30] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { claim() }
        }
    }
}

// MARK: - Usage

/// Reads the usage history Claude Desktop itself writes into each profile's data folder.
/// Codes from the app's own map: fh = 5-hour window, sd = 7-day window (values are percent).
enum UsageReader {
    static func read(dataDir: String) -> UsageReading? {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent("plan-usage-history.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = root["samples"] as? [[String: Any]]
        else { return nil }
        let version = root["version"] as? Int ?? 2
        let latest = samples
            .compactMap { s -> (Double, [String: Any])? in
                guard let t = (s["t"] as? NSNumber)?.doubleValue else { return nil }
                return (t, s)
            }
            .max { $0.0 < $1.0 }
        guard let latest else { return nil }
        let (t, entry) = latest
        let metrics: [String: Any] = version == 1 ? entry : (entry["u"] as? [String: Any] ?? [:])
        func num(_ k: String) -> Double? { (metrics[k] as? NSNumber)?.doubleValue }
        return UsageReading(
            fiveHour: num("fh"), week: num("sd"),
            observedAt: Date(timeIntervalSince1970: t / 1000))
    }
}

// MARK: - Notifications

enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(id: String, title: String, body: String, sound: Bool, profileID: String?) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        if sound { c.sound = .default }
        if let profileID { c.userInfo = ["profile": profileID] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }
}

// MARK: - Claude Code

enum ClaudeCode {
    static let marker = "swapdeck://"
    static let legacyMarker = "claudeswitcher:"   // hooks written before the rename

    static func settingsURL(_ codeDir: String) -> URL {
        URL(fileURLWithPath: codeDir).appendingPathComponent("settings.json")
    }

    private static func readSettings(_ codeDir: String) throws -> [String: Any] {
        try SafeJSON.read(settingsURL(codeDir))
    }

    private static func writeSettings(_ root: [String: Any], _ codeDir: String) throws {
        let url = settingsURL(codeDir)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            let bak = url.appendingPathExtension("swapdeck.bak")
            if !FileManager.default.fileExists(atPath: bak.path) {   // keep the first, untouched copy
                try? FileManager.default.copyItem(at: url, to: bak)
            }
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private static func isOurs(_ entry: Any) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: entry) else { return false }
        let text = String(decoding: data, as: UTF8.self)
        return text.contains("swapdeck:") || text.contains(legacyMarker)
    }

    /// Adds Stop + Notification hooks that tell Swapdeck which profile finished.
    static func installHooks(codeDir: String, profileID: String) throws {
        var root = try readSettings(codeDir)
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (event, kind) in [("Stop", "task-finished"), ("Notification", "needs-input")] {
            var list = (hooks[event] as? [Any] ?? []).filter { !isOurs($0) }
            list.append([
                "matcher": "",
                "hooks": [["type": "command",
                           "command": "open -g '\(marker)\(kind)?profile=\(profileID)'"]],
            ] as [String: Any])
            hooks[event] = list
        }
        root["hooks"] = hooks
        try writeSettings(root, codeDir)
    }

    static func removeHooks(codeDir: String) throws {
        var root = try readSettings(codeDir)
        guard var hooks = root["hooks"] as? [String: Any] else { return }
        let ours = ["Stop", "Notification"].contains { ((hooks[$0] as? [Any]) ?? []).contains(where: isOurs) }
        guard ours else { return }
        for event in ["Stop", "Notification"] {
            let list = (hooks[event] as? [Any] ?? []).filter { !isOurs($0) }
            if list.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = list }
        }
        root["hooks"] = hooks
        try writeSettings(root, codeDir)
    }

    /// ~/.swapdeck/aliases.sh with one `claude-<profile>` alias per Code profile.
    static func writeAliases(_ profiles: [Profile]) {
        var lines = ["# Written by Swapdeck. Source it from ~/.zshrc."]
        for p in profiles where !p.isPrimary {
            guard let dir = p.codeDir else { continue }
            lines.append("alias claude-\(p.id)='CLAUDE_CONFIG_DIR=\"\(dir)\" claude'")
        }
        try? FileManager.default.createDirectory(
            at: Paths.aliasesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(to: Paths.aliasesFile, atomically: true, encoding: .utf8)
    }

    static var shellLine: String {
        let file = "~/" + Paths.aliasesFile.path.replacingOccurrences(of: Paths.home.path + "/", with: "")
        return "[ -f \(file) ] && source \(file) # swapdeck"
    }
    /// Resolved, so a ~/.zshrc symlinked into a dotfiles repo is edited in place, not replaced.
    static var zshrc: URL { Paths.home.appendingPathComponent(".zshrc").resolvingSymlinksInPath() }
    /// Marks the line in ~/.zshrc; "# claude-switcher" is the marker from before the rename.
    static func isShellHookLine(_ line: String) -> Bool {
        line.contains("# swapdeck") || line.contains("# claude-switcher")
    }

    static func shellHookInstalled() -> Bool {
        guard let text = try? String(contentsOf: zshrc, encoding: .utf8) else { return false }
        return text.components(separatedBy: "\n").contains(where: isShellHookLine)
    }

    static func installShellHook() {
        guard !shellHookInstalled() else { return }
        let existing = (try? String(contentsOf: zshrc, encoding: .utf8)) ?? ""
        let sep = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        try? (existing + sep + shellLine + "\n").write(to: zshrc, atomically: true, encoding: .utf8)
    }
}

// MARK: - Account identity (for the "two profiles on one account" check)

enum AccountReader {
    static func accountID(dataDir: String) -> String? {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = root["lastKnownAccountUuid"]
        else { return nil }
        if let s = value as? String { return s.isEmpty ? nil : s }
        return nil   // null when signed out
    }
}

// MARK: - Additions for the redesigned window

extension UsageReader {
    /// The 7-day limit (sd) over the last `days` days, oldest first, for the account page chart.
    static func history(dataDir: String, days: Double = 7) -> [(date: Date, value: Double)] {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent("plan-usage-history.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = root["samples"] as? [[String: Any]]
        else { return [] }
        let version = root["version"] as? Int ?? 2
        let since = Date().addingTimeInterval(-days * 86400)
        return samples.compactMap { s -> (date: Date, value: Double)? in
            guard let t = (s["t"] as? NSNumber)?.doubleValue else { return nil }
            let metrics: [String: Any] = version == 1 ? s : (s["u"] as? [String: Any] ?? [:])
            guard let v = (metrics["sd"] as? NSNumber)?.doubleValue else { return nil }
            let date = Date(timeIntervalSince1970: t / 1000)
            return date >= since ? (date, v) : nil
        }
        .sorted { $0.date < $1.date }
    }
}

extension LinkBroker {
    /// Name of the app that opens claude:// links right now.
    static func handlerName() -> String? {
        guard let id = currentHandler("claude"),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

extension ClaudeCode {
    static func removeShellHook() {
        guard let text = try? String(contentsOf: zshrc, encoding: .utf8) else { return }
        let kept = text.components(separatedBy: "\n").filter { !isShellHookLine($0) }
        try? kept.joined(separator: "\n").write(to: zshrc, atomically: true, encoding: .utf8)
    }
}

// MARK: - Extensions

/// Copies desktop extensions between profiles. Their settings
/// ("Claude Extensions Settings/<id>.json", which hold API keys and folder grants) are never copied.
enum Extensions {
    static let dirName = "Claude Extensions"
    static let registryName = "extensions-installations.json"

    static func installed(in dataDir: String) -> Set<String> {
        let dir = URL(fileURLWithPath: dataDir).appendingPathComponent(dirName)
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return [] }
        return Set(items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent))
    }

    /// Local MCP servers from the profile's claude_desktop_config.json: name -> what runs it
    /// (the command's file name, or the host of a remote URL). Args and env are never read out,
    /// because they often hold API keys.
    static func localServers(in dataDir: String) -> [String: String] {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent("claude_desktop_config.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any]
        else { return [:] }
        var out: [String: String] = [:]
        for (name, value) in servers {
            let entry = value as? [String: Any] ?? [:]
            if let cmd = entry["command"] as? String {
                out[name] = URL(fileURLWithPath: cmd).lastPathComponent
            } else if let u = entry["url"] as? String {
                out[name] = URL(string: u)?.host ?? "remote"
            } else {
                out[name] = "custom"
            }
        }
        return out
    }

    private static func readRegistry(_ dataDir: String) throws -> [String: Any] {
        try SafeJSON.read(URL(fileURLWithPath: dataDir).appendingPathComponent(registryName))
    }

    private static func writeRegistry(_ root: [String: Any], _ dataDir: String) throws {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent(registryName)
        if FileManager.default.fileExists(atPath: url.path) {
            let bak = url.appendingPathExtension("swapdeck.bak")
            if !FileManager.default.fileExists(atPath: bak.path) {   // keep the first, untouched copy
                try? FileManager.default.copyItem(at: url, to: bak)
            }
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        try data.write(to: url, options: .atomic)
    }

    static func copy(_ id: String, from source: String, to target: String) throws {
        let fm = FileManager.default
        // Read both registries first, so an unreadable one stops us before anything is copied.
        var targetRoot = try readRegistry(target)
        let sourceRoot = try readRegistry(source)
        let src = URL(fileURLWithPath: source).appendingPathComponent(dirName).appendingPathComponent(id)
        let dstDir = URL(fileURLWithPath: target).appendingPathComponent(dirName)
        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        let dst = dstDir.appendingPathComponent(id)
        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
        try fm.copyItem(at: src, to: dst)

        var exts = targetRoot["extensions"] as? [String: Any] ?? [:]
        if let entry = (sourceRoot["extensions"] as? [String: Any])?[id] {
            exts[id] = entry
        }
        targetRoot["extensions"] = exts
        try writeRegistry(targetRoot, target)
    }

    static func remove(_ id: String, from dataDir: String) throws {
        var root = try readRegistry(dataDir)
        let dir = URL(fileURLWithPath: dataDir).appendingPathComponent(dirName).appendingPathComponent(id)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
        var exts = root["extensions"] as? [String: Any] ?? [:]
        exts.removeValue(forKey: id)
        root["extensions"] = exts
        try writeRegistry(root, dataDir)
    }
}

// MARK: - JSON files owned by Claude

enum SafeJSON {
    struct Unreadable: LocalizedError {
        let url: URL
        var errorDescription: String? {
            L("\(url.lastPathComponent) n’est pas un JSON valide ; rien n’a été modifié.",
              "\(url.lastPathComponent) isn't valid JSON; nothing was changed.")
        }
    }

    /// Missing file = empty object. A file that exists but doesn't parse is an error, so
    /// callers never write back over settings they couldn't read.
    static func read(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Unreadable(url: url)
        }
        return root
    }
}
