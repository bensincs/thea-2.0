import SwiftUI
import TheaFigure

// Every colour the app uses, once for light and once for dark.
func shade(_ light: SIMD3<Double>, _ dark: SIMD3<Double>) -> Color {
    #if os(macOS)
    Color(nsColor: NSColor(name: nil) { let c = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light; return NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1) })
    #else
    Color(uiColor: UIColor { let c = $0.userInterfaceStyle == .dark ? dark : light; return UIColor(red: c.x, green: c.y, blue: c.z, alpha: 1) })
    #endif
}
/// Behind everything.
let ink = shade(SIMD3(0.965, 0.965, 0.976), SIMD3(0.07, 0.07, 0.11))
/// Where a page starts, a touch lighter than `ink` in the dark.
let glow = shade(SIMD3(0.985, 0.985, 0.992), SIMD3(0.105, 0.1, 0.16))
let side = shade(SIMD3(0.925, 0.925, 0.945), SIMD3(0.055, 0.055, 0.09))
/// Groups of rows.
let panel = shade(SIMD3(1, 1, 1), SIMD3(0.118, 0.116, 0.162))
/// Words that need care, readable on `panel` in both.
let caution = shade(SIMD3(0.69, 0.31, 0), SIMD3(1, 0.65, 0.25))
let good = shade(SIMD3(0.08, 0.46, 0.2), SIMD3(0.35, 0.83, 0.48))
let stop = shade(SIMD3(0.76, 0.14, 0.19), SIMD3(1, 0.55, 0.55))
/// Lines and quiet fills.
let hair = Color.primary.opacity(0.09), well = Color.primary.opacity(0.06)

/// The app wears her colour. Views that watch the model or `Appearance` follow it at once.
@MainActor var accent: Color { Color(rgb: Appearance.shared.look.accent) }
/// Her colour for words and small icons.
@MainActor var pale: Color { let look = Appearance.shared.look; return shade(look.accent, look.pale) }

/// Light, dark, or whatever the device is set to. Kept on each device.
public enum Theme: String, CaseIterable {
    case system, light, dark
    static let key = "theme"
    var title: String { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
    @MainActor public static func apply(_ theme: Theme? = nil) {
        let chosen = theme ?? UserDefaults.standard.string(forKey: key).flatMap(Theme.init) ?? .system
        #if os(macOS)
        NSApplication.shared.appearance = chosen == .system ? nil : NSAppearance(named: chosen == .dark ? .darkAqua : .aqua)
        #else
        // On the window rather than a view, so open sheets change too and System really lets go.
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { for window in scene.windows { window.overrideUserInterfaceStyle = chosen == .system ? .unspecified : chosen == .dark ? .dark : .light } }
        #endif
    }
}
#if os(macOS)
/// Small pictures of each, as in System Settings.
struct ThemePicker: View {
    @AppStorage(Theme.key) private var theme = Theme.system
    var body: some View {
        HStack(spacing: 14) { ForEach(Theme.allCases, id: \.self) { option in
            Button { theme = option } label: {
                VStack(spacing: 5) {
                    ZStack { if option == .system { HStack(spacing: 0) { sample(false); sample(true) } } else { sample(option == .dark) } }
                        .frame(width: 68, height: 44).clipShape(RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(hair))
                        .padding(3).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme == option ? accent : .clear, lineWidth: 2))
                    Text(option.title).font(.system(size: 11, weight: theme == option ? .semibold : .regular))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(theme == option ? .isSelected : [])
        } }.onChange(of: theme) { Theme.apply(theme) }
    }
    private func sample(_ dark: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Color(white: dark ? 0.13 : 0.95)
            VStack(alignment: .leading, spacing: 4) { Capsule().fill(accent).frame(width: 14, height: 4); Capsule().fill(Color(white: dark ? 0.45 : 0.72)).frame(width: 22, height: 3); Capsule().fill(Color(white: dark ? 0.32 : 0.82)).frame(width: 18, height: 3) }.padding(8)
        }
    }
}

// MARK: Parts every page is built from

/// A titled group of rows, with lines between them.
struct Block<Content: View, Accessory: View>: View {
    let title: String?, detail: String?; @ViewBuilder let content: () -> Content, accessory: () -> Accessory
    @Environment(\.colorScheme) private var scheme
    init(_ title: String? = nil, _ detail: String? = nil, @ViewBuilder content: @escaping () -> Content, @ViewBuilder accessory: @escaping () -> Accessory) { self.title = title; self.detail = detail; self.content = content; self.accessory = accessory }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader); if let detail { Hint(detail) } }
                    Spacer(minLength: 0); accessory()
                }.padding(.horizontal, 2)
            }
            _VariadicView.Tree(Lined()) { content() }.font(.system(size: 13)).background(panel, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hair)).background { if scheme == .light { RoundedRectangle(cornerRadius: 12).fill(panel).shadow(color: .black.opacity(0.05), radius: 3, y: 1) } }
        }.padding(.bottom, 8)
    }
}
extension Block where Accessory == EmptyView { init(_ title: String? = nil, _ detail: String? = nil, @ViewBuilder content: @escaping () -> Content) { self.init(title, detail, content: content) { EmptyView() } } }
private struct Lined: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(alignment: .leading, spacing: 0) { ForEach(children) { child in
            child.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            if child.id != children.last?.id { Rectangle().fill(hair).frame(height: 1).padding(.leading, 14) }
        } }
    }
}
/// What it is on the left, what you can do on the right.
struct Row<Control: View>: View {
    let title: String, detail: String?; @ViewBuilder let control: () -> Control
    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: @escaping () -> Control) { self.title = title; self.detail = detail; self.control = control }
    var body: some View {
        HStack(spacing: 16) { VStack(alignment: .leading, spacing: 2) { Text(title); if let detail { Hint(detail) } }; Spacer(minLength: 0); control().accessibilityLabel(title) }
    }
}
struct SwitchRow: View {
    let title: String, detail: String?; @Binding var on: Bool
    init(_ title: String, _ detail: String?, _ on: Binding<Bool>) { self.title = title; self.detail = detail; _on = on }
    init(_ title: String, _ on: Binding<Bool>) { self.init(title, nil, on) }
    var body: some View { Toggle(isOn: $on) { VStack(alignment: .leading, spacing: 2) { Text(title); if let detail { Hint(detail) } }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small) }
}
/// A slider with a word at each end.
struct EndsRow: View {
    let title: String; @Binding var value: Double; let range: ClosedRange<Double>, low: String, high: String
    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ low: String, _ high: String) { self.title = title; _value = value; self.range = range; self.low = low; self.high = high }
    var body: some View { HStack(spacing: 8) { Text(title); Spacer(minLength: 8); Text(low).font(.system(size: 11)).foregroundStyle(.secondary); Slider(value: $value, in: range).controlSize(.small).frame(width: 230).accessibilityLabel(title); Text(high).font(.system(size: 11)).foregroundStyle(.secondary) } }
}
extension View { func card() -> some View { padding(14).frame(maxWidth: .infinity, alignment: .leading).background(panel, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hair)) } }
struct Hint: View { let text: String; init(_ text: String) { self.text = text }; var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
/// Something to know before going on, or something that went wrong.
struct Caution: View {
    let text: String; init(_ text: String) { self.text = text }
    var body: some View { HStack(alignment: .firstTextBaseline, spacing: 7) { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).accessibilityHidden(true); Text(text).fixedSize(horizontal: false, vertical: true) }.font(.system(size: 12)).foregroundStyle(caution) }
}
/// A quiet button for things done rarely, so a list is not a wall of buttons.
struct IconButton: View {
    let symbol: String, title: String, action: () -> Void
    @State private var over = false
    init(_ symbol: String, _ title: String, action: @escaping () -> Void) { self.symbol = symbol; self.title = title; self.action = action }
    var body: some View { Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(over ? .primary : .secondary).frame(width: 26, height: 26).background(over ? well : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(.plain).onHover { over = $0 }.help(title).accessibilityLabel(title) }
}
struct StatusPill: View {
    let text: String, color: Color
    var body: some View { HStack(spacing: 5) { Circle().fill(color).frame(width: 6, height: 6); Text(text).font(.system(size: 11, weight: .medium)) }.padding(.horizontal, 8).padding(.vertical, 3).background(color.opacity(0.13), in: Capsule()) }
}
struct Blank: View {
    let symbol: String, title: String, text: String
    init(_ symbol: String, _ title: String, _ text: String) { self.symbol = symbol; self.title = title; self.text = text }
    var body: some View { VStack(spacing: 8) { Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(pale).padding(.bottom, 4).accessibilityHidden(true); Text(title).font(.system(size: 15, weight: .semibold)); Hint(text).multilineTextAlignment(.center).frame(maxWidth: 340) }.frame(maxWidth: .infinity).padding(.vertical, 72) }
}
/// Save and Undo, only while there is something to save.
struct SaveBar: View {
    let saving: Bool, ready: Bool; let undo: (() -> Void)?, save: () -> Void
    init(saving: Bool = false, ready: Bool = true, undo: (() -> Void)? = nil, save: @escaping () -> Void) { self.saving = saving; self.ready = ready; self.undo = undo; self.save = save }
    var body: some View { HStack { Spacer(); if let undo { Button("Undo", action: undo).disabled(saving) }; Button(saving ? "Saving…" : "Save", action: save).buttonStyle(.borderedProminent).disabled(saving || !ready) } }
}
#endif
