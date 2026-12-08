import AppKit
import SwiftUI
import UserNotifications

@main
@MainActor
struct SwapdeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    // A computed property (not @StateObject) so the main-actor singleton is only touched on the main actor.
    private var state: AppState { AppState.shared }

    var body: some Scene {
        // First scene, so it is the window that opens at launch and when the Dock icon is clicked.
        Window("Swapdeck", id: "main") {
            RootView().environmentObject(state)
        }
        .defaultSize(width: 1040, height: 720)
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("Ajouter un compte…", "Add Account…")) {
                    state.showWindow(.accounts)
                    state.showAddSheet = true
                }
                .keyboardShortcut("n")
            }
            CommandGroup(replacing: .appSettings) {
                Button(L("Réglages…", "Settings…")) { state.showWindow(.settings) }
                    .keyboardShortcut(",")
            }
            CommandMenu(L("Comptes", "Accounts")) { AccountCommands(state: state) }
        }

        MenuBarExtra {
            PopoverView().environmentObject(state)
        } label: {
            MenuBarLabel(state: state)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The Accounts menu: ⌘0 for the list, ⌘1…9 for each account's page.
struct AccountCommands: View {
    @ObservedObject var state: AppState
    var body: some View {
        Button(L("Tous les comptes", "All Accounts")) { state.showWindow(.accounts) }
            .keyboardShortcut("0")
        Divider()
        ForEach(Array(state.profiles.prefix(9).enumerated()), id: \.element.id) { i, p in
            Button(p.name) { state.showWindow(.account(p.id)) }
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
        }
        Divider()
        if let p = state.frontProfile {
            Button(L("Ouvrir \(p.name)", "Open \(p.name)")) { state.open(p) }
                .keyboardShortcut("o")
        }
        Button(L("Connexion sûre pour \(state.frontProfile?.name ?? "…")", "Safe Sign-in for \(state.frontProfile?.name ?? "…")")) {
            if let p = state.frontProfile { state.safeSignIn(p) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in AppState.shared.start() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            AppState.shared.start()
            for url in urls { AppState.shared.handle(url: url) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["profile"] as? String
        Task { @MainActor in
            if let id, let p = AppState.shared.profile(id) { AppState.shared.open(p) }
        }
        completionHandler()
    }
}

/// Always on screen, so it is also what opens the main window when something asks for it
/// (shortcut, notification, menu) via `state.windowRequest`.
struct MenuBarLabel: View {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: Glyph.image(dot: state.menuDot))
            if !state.compactMenuBar && !state.menuText.isEmpty { Text(state.menuText) }
        }
        .onChange(of: state.windowRequest) { _ in
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// Two linked circles (one per account). Template image, so it follows light and dark;
/// with a status dot it is drawn in the label colour instead, so the dot keeps its colour.
enum Glyph {
    /// The same two linked circles, large and in colour, for the welcome screen.
    static func large() -> NSImage {
        NSImage(size: NSSize(width: 96, height: 64), flipped: false) { _ in
            for (cx, color) in [(36.0, NSColor(hex: "#D9774C")!), (60.0, NSColor(hex: "#2F5BD3")!)] {
                color.setStroke()
                let p = NSBezierPath(ovalIn: NSRect(x: cx - 20, y: 12, width: 40, height: 40))
                p.lineWidth = 6
                p.stroke()
            }
            return true
        }
    }

    static func image(dot: NSColor?) -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            let ink: NSColor = dot == nil ? .black : .labelColor
            ink.setStroke()
            for cx in [7.0, 13.0] {
                let p = NSBezierPath(ovalIn: NSRect(x: cx - 4.5, y: 3.5, width: 9, height: 9))
                p.lineWidth = 1.7
                p.stroke()
            }
            if let dot {
                dot.setFill()
                NSBezierPath(ovalIn: NSRect(x: 15, y: 10.5, width: 5, height: 5)).fill()
            }
            return true
        }
        img.isTemplate = (dot == nil)
        return img
    }
}
