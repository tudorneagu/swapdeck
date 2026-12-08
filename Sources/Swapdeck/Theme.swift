import AppKit
import SwiftUI

// MARK: - Language (French / English, chosen in Settings › General)

enum Lang {
    /// "system", "fr" or "en".
    static var setting: String {
        get { UserDefaults.standard.string(forKey: "language") ?? "system" }
        set { UserDefaults.standard.set(newValue, forKey: "language") }
    }
    static var isFrench: Bool {
        switch setting {
        case "fr": return true
        case "en": return false
        default: return (Locale.preferredLanguages.first ?? "en").hasPrefix("fr")
        }
    }
}

/// Every user-facing string goes through this, French first.
func L(_ fr: String, _ en: String) -> String { Lang.isFrench ? fr : en }

// MARK: - Colours

enum Theme {
    static let accent = Color(hex: "#2F5BD3")
    static let ok = Color(red: 0.12, green: 0.62, blue: 0.33)
    static let warn = Color(red: 0.82, green: 0.45, blue: 0.0)
    static let danger = Color(red: 0.78, green: 0.21, blue: 0.16)
}

extension Profile {
    var gradient: LinearGradient {
        let base = NSColor(hex: colorHex) ?? .systemBlue
        let light = base.blended(withFraction: 0.28, of: .white) ?? base
        let dark = base.blended(withFraction: 0.18, of: .black) ?? base
        return LinearGradient(colors: [Color(nsColor: light), Color(nsColor: dark)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Building blocks shared by every screen

/// The account's icon: a rounded square in its colour with its first letter.
struct AccountBadge: View {
    let profile: Profile
    var size: CGFloat = 40
    var dimmed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(profile.gradient)
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
            Text(profile.letter)
                .font(.system(size: size * 0.46, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .opacity(dimmed ? 0.55 : 1)
        .shadow(color: profile.color.opacity(size > 30 ? 0.35 : 0), radius: size * 0.14, y: size * 0.07)
        .accessibilityHidden(true)
    }
}

/// White rounded card with a soft shadow, as in the design.
struct CardModifier: ViewModifier {
    var padding: CGFloat
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07)))
            .shadow(color: .black.opacity(0.07), radius: 14, y: 6)
    }
}

extension View {
    func card(padding: CGFloat = 18) -> some View { modifier(CardModifier(padding: padding)) }
}

/// Big bold title with a grey line under it, and optional buttons on the right.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 30, weight: .heavy)).tracking(-0.5)
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

struct CardTitle: View {
    let text: String
    var body: some View { Text(text).font(.headline) }
}

/// One keyboard key, drawn like a real key cap.
struct KeyCap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .semibold))
            .frame(minWidth: 26, minHeight: 26)
            .padding(.horizontal, label.count > 1 ? 6 : 0)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [Color(nsColor: .controlBackgroundColor), Color(nsColor: .windowBackgroundColor)],
                                     startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 0, y: 1)
    }
}

struct KeyComboView: View {
    let combo: KeyCombo?
    var body: some View {
        if let combo {
            HStack(spacing: 4) { ForEach(Array(combo.symbols.enumerated()), id: \.offset) { KeyCap(label: $0.element) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combo.symbols.joined())
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
}

struct StatusDot: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true) }
}

/// Label, big percentage and a thin bar in the account's colour.
struct UsageMeter: View {
    let label: String
    let value: Double?
    let tint: Color
    var big = true

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(value.map { "\(Int($0)) %" } ?? "—")
                    .font(big ? .system(size: 20, weight: .bold) : .caption.weight(.semibold))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.18))
                    Capsule().fill(barColor)
                        .frame(width: g.size.width * CGFloat(min(max((value ?? 0) / 100, 0), 1)))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value.map { "\(Int($0)) %" } ?? "—")")
    }

    private var barColor: Color {
        guard let v = value else { return tint }
        return v >= 100 ? Theme.danger : (v >= 90 ? Theme.warn : tint)
    }
}

/// Prominent blue capsule-ish button used for main actions.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1)))
            .foregroundStyle(.white)
            .shadow(color: Theme.accent.opacity(0.45), radius: 8, y: 4)
    }
}

struct SoftButtonStyle: ButtonStyle {
    var tint: Color = .primary
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill((tint == .primary ? Color.primary : tint).opacity(configuration.isPressed ? 0.16 : 0.08)))
            .foregroundStyle(tint == .primary ? Color.primary : tint)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle { static var primaryAction: PrimaryButtonStyle { .init() } }
extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: SoftButtonStyle { .init() }
    static func soft(_ tint: Color) -> SoftButtonStyle { .init(tint: tint) }
}

struct ColorSwatches: View {
    @Binding var selection: String
    var body: some View {
        HStack(spacing: 12) {
            ForEach(profilePalette, id: \.1) { name, hex in
                Button { selection = hex } label: {
                    Circle().fill(Color(hex: hex)).frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: selection == hex ? 3 : 0))
                        .overlay(Circle().strokeBorder(Color(hex: hex), lineWidth: selection == hex ? 2 : 0).padding(-3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(colorName(name))
                .accessibilityAddTraits(selection == hex ? .isSelected : [])
            }
        }
        .padding(4)
    }

    private func colorName(_ en: String) -> String {
        let fr = ["Blue": "Bleu", "Clay": "Argile", "Green": "Vert", "Violet": "Violet", "Pink": "Rose", "Graphite": "Graphite"]
        return L(fr[en] ?? en, en)
    }
}
