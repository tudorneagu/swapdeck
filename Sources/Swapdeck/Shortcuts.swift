import AppKit
import Carbon
import SwiftUI

// MARK: - A key plus modifiers, in Carbon terms (what RegisterEventHotKey takes)

struct KeyCombo: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var mods: UInt32

    var symbols: [String] {
        var s: [String] = []
        if mods & UInt32(controlKey) != 0 { s.append("⌃") }
        if mods & UInt32(optionKey) != 0 { s.append("⌥") }
        if mods & UInt32(shiftKey) != 0 { s.append("⇧") }
        if mods & UInt32(cmdKey) != 0 { s.append("⌘") }
        s.append(KeyCombo.keyName(keyCode))
        return s
    }

    var label: String { symbols.joined() }

    /// From a key press while recording. Needs ⌘, ⌥ or ⌃ so it can't swallow normal typing.
    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        guard m & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), mods: m)
    }

    init(keyCode: UInt32, mods: UInt32) {
        self.keyCode = keyCode
        self.mods = mods
    }

    static let digitCodes: [UInt32] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]   // 1…9
    static let zeroCode: UInt32 = 0x1D

    static func keyName(_ code: UInt32) -> String {
        let names: [UInt32: String] = [
            0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G", 0x04: "H", 0x22: "I",
            0x26: "J", 0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O", 0x23: "P", 0x0C: "Q", 0x0F: "R",
            0x01: "S", 0x11: "T", 0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X", 0x10: "Y", 0x06: "Z",
            0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9", 0x1D: "0",
            0x30: "Tab", 0x31: "Space", 0x24: "↩", 0x33: "⌫", 0x35: "Esc", 0x32: "`", 0x1B: "-", 0x18: "=",
            0x21: "[", 0x1E: "]", 0x29: ";", 0x27: "'", 0x2B: ",", 0x2F: ".", 0x2C: "/", 0x2A: "\\",
            0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
            0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8",
            0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
        ]
        return names[code] ?? "#\(code)"
    }
}

/// The four modifier pairs offered for the "account number" shortcuts.
enum ModifierSet: Int, CaseIterable, Identifiable {
    case optCmd, ctrlOpt, ctrlCmd, shiftCmd
    var id: Int { rawValue }
    var carbon: UInt32 {
        switch self {
        case .optCmd: return UInt32(optionKey | cmdKey)
        case .ctrlOpt: return UInt32(controlKey | optionKey)
        case .ctrlCmd: return UInt32(controlKey | cmdKey)
        case .shiftCmd: return UInt32(shiftKey | cmdKey)
        }
    }
    var symbols: String { KeyCombo(keyCode: 0, mods: carbon).symbols.dropLast().joined() }
}

// MARK: - Saved choices

enum ShortcutPrefs {
    private static let d = UserDefaults.standard

    static var modifierSet: ModifierSet {
        get { ModifierSet(rawValue: d.integer(forKey: "shortcutModifiers")) ?? .optCmd }
        set { d.set(newValue.rawValue, forKey: "shortcutModifiers") }
    }

    private static func combo(_ key: String) -> KeyCombo? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(KeyCombo.self, from: data)
    }
    private static func set(_ c: KeyCombo?, _ key: String) {
        if let c, let data = try? JSONEncoder().encode(c) { d.set(data, forKey: key) } else { d.removeObject(forKey: key) }
    }

    /// A shortcut recorded for one account, replacing modifier + number.
    static func custom(for id: String) -> KeyCombo? { combo("shortcut.account.\(id)") }
    static func setCustom(_ c: KeyCombo?, for id: String) { set(c, "shortcut.account.\(id)") }

    /// Opens the Swapdeck window. Default ⌥⌘0.
    static var openMain: KeyCombo? {
        get { d.object(forKey: "shortcut.openMain") == nil ? KeyCombo(keyCode: KeyCombo.zeroCode, mods: UInt32(optionKey | cmdKey)) : combo("shortcut.openMain") }
        set {
            if newValue == nil { d.set(Data(), forKey: "shortcut.openMain") } else { set(newValue, "shortcut.openMain") }
        }
    }

    /// Switches to the next account. None by default.
    static var next: KeyCombo? {
        get { combo("shortcut.next") }
        set { set(newValue, "shortcut.next") }
    }

    /// The shortcut an account actually gets: its own, else modifier + its position (1…9).
    static func effective(for p: Profile, index: Int) -> KeyCombo? {
        if let c = custom(for: p.id) { return c }
        guard index < KeyCombo.digitCodes.count else { return nil }
        return KeyCombo(keyCode: KeyCombo.digitCodes[index], mods: modifierSet.carbon)
    }
}

// MARK: - Global hot keys (Carbon: no Accessibility permission needed)

final class HotKeys {
    static let shared = HotKeys()

    enum Action { case account(Int), openMain, next }
    var handler: ((Action) -> Void)?

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: Action] = [:]
    private var handlerInstalled = false

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "hotkeysEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hotkeysEnabled") }
    }

    /// Registers every shortcut. Returns the keys of those macOS refused (already taken):
    /// "account.<id>", "openMain" or "next".
    @discardableResult
    func register(profiles: [Profile]) -> Set<String> {
        unregister()
        guard HotKeys.enabled else { return [] }
        installHandler()
        var failed: Set<String> = []
        var used: Set<KeyCombo> = []

        func add(_ combo: KeyCombo?, id: UInt32, action: Action, key: String) {
            guard let combo else { return }
            if used.contains(combo) { failed.insert(key); return }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: OSType(0x4353_5754), id: id) // 'CSWT'
            let status = RegisterEventHotKey(combo.keyCode, combo.mods, hkID, GetApplicationEventTarget(), 0, &ref)
            if status == OSStatus(noErr), let ref {
                refs.append(ref)
                actions[id] = action
                used.insert(combo)
            } else {
                failed.insert(key)
            }
        }

        for (i, p) in profiles.enumerated() {
            add(ShortcutPrefs.effective(for: p, index: i), id: UInt32(i), action: .account(i), key: "account.\(p.id)")
        }
        add(ShortcutPrefs.openMain, id: 1000, action: .openMain, key: "openMain")
        add(ShortcutPrefs.next, id: 1001, action: .next, key: "next")
        return failed
    }

    func unregister() {
        for r in refs { UnregisterEventHotKey(r) }
        refs = []
        actions = [:]
    }

    fileprivate func fire(_ id: UInt32) {
        guard let a = actions[id] else { return }
        handler?(a)
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.shared.fire(id) }
            return OSStatus(noErr)
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }
}

// MARK: - Recorder

/// Shows a shortcut and lets the user record a new one by pressing it. Esc cancels.
struct ShortcutRecorder: View {
    @EnvironmentObject var state: AppState
    let combo: KeyCombo?
    var conflict = false
    var allowClear = false
    let onSet: (KeyCombo?) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            if recording {
                HStack(spacing: 8) {
                    Circle().fill(Theme.accent).frame(width: 8, height: 8)
                    Text(L("Appuie sur les touches…", "Press the keys…"))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.accent.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent, lineWidth: 1.5))
                Button(L("Annuler", "Cancel")) { stop() }.buttonStyle(.soft)
            } else {
                if conflict {
                    Label(L("Déjà utilisé par une autre app", "Already used by another app"), systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.warn)
                }
                KeyComboView(combo: combo).opacity(conflict ? 0.5 : 1)
                Button(combo == nil ? L("Définir", "Set") : L("Modifier", "Change")) { start() }.buttonStyle(.soft)
                if allowClear && combo != nil {
                    Button { onSet(nil) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel(L("Effacer le raccourci", "Clear shortcut"))
                }
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        HotKeys.shared.unregister()   // so pressing the current shortcut is recorded, not fired
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }               // Esc
            if let c = KeyCombo(event: e) { onSet(c); stop(); return nil }
            NSSound.beep()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false; state.registerHotkeys() }
    }
}
