import AppKit
import SwiftUI

/// One Claude account. The main Claude app is a profile too (`isPrimary`).
struct Profile: Codable, Identifiable, Hashable {
    var id: String            // slug, stable forever: it is baked into the bundle id and folders
    var name: String
    var colorHex: String
    var isPrimary: Bool
    var bundleID: String
    var appPath: String
    var dataDir: String
    var codeDir: String?      // CLAUDE_CONFIG_DIR for Claude Code; nil = no Code profile
    var openAtLogin: Bool
    var notifyTasks: Bool
    var builtVersion: String?

    var letter: String { String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased() }
    var appURL: URL { URL(fileURLWithPath: appPath) }
    var color: Color { Color(hex: colorHex) }
    var codeCommand: String? {
        guard codeDir != nil else { return nil }
        return isPrimary ? "claude" : "claude-\(id)"
    }
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let support = current("Library/Application Support/Swapdeck", legacy: "Library/Application Support/Claude Switcher")
    static let profilesFile = support.appendingPathComponent("profiles.json")
    static let profileData = support.appendingPathComponent("Profiles")
    static let instancesDir = current("Applications/Swapdeck", legacy: "Applications/Claude Switcher")
    static let mainClaude = URL(fileURLWithPath: "/Applications/Claude.app")
    static let mainData = home.appendingPathComponent("Library/Application Support/Claude")
    static let aliasesFile = current(".swapdeck", legacy: ".claude-switcher").appendingPathComponent("aliases.sh")

    /// The app was first called "Claude Switcher". Installs from then keep their folders (the
    /// copies of Claude and their data are stored by absolute path), so use the old folder
    /// when it exists and the new one doesn't.
    private static func current(_ path: String, legacy: String) -> URL {
        let new = home.appendingPathComponent(path)
        let old = home.appendingPathComponent(legacy)
        let fm = FileManager.default
        return !fm.fileExists(atPath: new.path) && fm.fileExists(atPath: old.path) ? old : new
    }

    static func slug(_ name: String) -> String {
        let lower = name.lowercased()
        var out = ""
        var lastDash = false
        for ch in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) && ch.isASCII {
                out.unicodeScalars.append(ch)
                lastDash = false
            } else if !lastDash {
                out.append("-")
                lastDash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "profile" : trimmed
    }

    /// Reads an app's version straight from its Info.plist (Bundle caches, which would hide updates).
    static func version(ofApp url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plist) else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }

    static func bundleID(ofApp url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleIdentifier"] as? String
    }
}

struct ProfileStore {
    func load() -> [Profile] {
        guard let data = try? Data(contentsOf: Paths.profilesFile),
              let list = try? JSONDecoder().decode([Profile].self, from: data)
        else { return [] }
        return list
    }

    func save(_ profiles: [Profile]) {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(profiles) {
            try? data.write(to: Paths.profilesFile, options: .atomic)
        }
    }
}

struct UsageReading: Equatable {
    var fiveHour: Double?
    var week: Double?
    var observedAt: Date
    var tightest: Double? { [fiveHour, week].compactMap { $0 }.max() }
}

struct TaskEvent: Equatable {
    enum Kind: String { case finished = "task-finished", needsInput = "needs-input" }
    var profileID: String
    var kind: Kind
    var date: Date
}

struct HealthReport: Equatable {
    var problems: [String] = []
    var linkTargetName: String?
    var checked: Bool = false
    var ok: Bool { checked && problems.isEmpty }
}

let profilePalette: [(String, String)] = [
    ("Blue", "#2F5BD3"), ("Clay", "#D9774C"), ("Green", "#3A8A5C"),
    ("Violet", "#7A4FC9"), ("Pink", "#C2427A"), ("Graphite", "#4A4E59"),
]

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255,
            alpha: 1)
    }
}

extension Color {
    init(hex: String) { self.init(nsColor: NSColor(hex: hex) ?? .systemBlue) }
}
