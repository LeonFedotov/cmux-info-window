// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import InfoCore
import SwiftUI

func hex(_ v: UInt32) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }

/// Chart and surface colours, checked for colour blindness and contrast in both modes.
struct Look {
    var dark: Bool, u: CGFloat
    func pick(_ light: UInt32, _ night: UInt32) -> Color { hex(dark ? night : light) }
    var surface: Color { pick(0xffffff, 0x191919) }
    var well: Color { pick(0xf9f9f9, 0x0b0b0b) }
    var ink: Color { pick(0x191919, 0xefefef) }
    var ink2: Color { pick(0x666666, 0x9c9c9c) }
    var grid: Color { pick(0xe7e7e7, 0x303030) }
    var axis: Color { pick(0xc2c2c2, 0x474747) }
    var track: Color { pick(0xcce3fd, 0x0e3d7e) }
    var edge: Color { (dark ? Color.white : .black).opacity(0.1) }
    var hover: Color { (dark ? Color.white : .black).opacity(0.06) }
    let good = hex(0x0aac23), warning = hex(0xfbb315), critical = hex(0xdc3c3d)
    func color(_ f: Family) -> Color {
        switch f { case .opus: pick(0x257de0, 0x338ced); case .mythos: pick(0xf47230, 0xe76624); case .fable: pick(0x00b894, 0x00a888); case .gpt: pick(0xf2a600, 0xd28e05); case .other: pick(0xee7fac, 0xe24d8b) }
    }
    var accent: Color { color(.opus) }
    func font(_ size: CGFloat = 1, _ weight: Font.Weight = .regular) -> Font { .system(size: u * size, weight: weight) }
}
private struct LookKey: EnvironmentKey { static let defaultValue = Look(dark: true, u: 14) }
extension EnvironmentValues { var look: Look { get { self[LookKey.self] } set { self[LookKey.self] = newValue } } }

struct Card<Content: View>: View {
    @Environment(\.look) var look
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: look.u * 0.7) { content }
            .padding(look.u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(look.surface, in: RoundedRectangle(cornerRadius: look.u * 0.8))
            .overlay(RoundedRectangle(cornerRadius: look.u * 0.8).strokeBorder(LinearGradient(colors: [(look.dark ? Color.white : .white).opacity(look.dark ? 0.22 : 0.9), look.edge], startPoint: .top, endPoint: .bottom)))
            .compositingGroup().shadow(color: .black.opacity(look.dark ? 0.55 : 0.14), radius: look.u * 0.7, y: look.u * 0.35).shadow(color: .black.opacity(look.dark ? 0.35 : 0.07), radius: 1.5, y: 1)
    }
}
struct Heading: View {
    @Environment(\.look) var look
    var text: String
    var body: some View { Text(text).font(look.font(0.95, .semibold)).foregroundStyle(look.ink2).lineLimit(1).accessibilityAddTraits(.isHeader) }
}
struct Chip<Content: View>: View {
    @Environment(\.look) var look
    @ViewBuilder var content: Content
    var body: some View { HStack(spacing: look.u * 0.4) { content }.font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1).padding(.horizontal, look.u * 0.6).padding(.vertical, look.u * 0.12).overlay(Capsule().strokeBorder(look.edge)) }
}
/// A timer that ticks by itself, so a second passing redraws these digits and nothing else.
struct Ticking: View {
    let since: Date
    var body: some View { TimelineView(.periodic(from: since, by: 1)) { t in Text(Rules.timer(t.date.timeIntervalSince(since))) } }
}
struct Meter: View {
    @Environment(\.look) var look
    var share: Double, warn = 0.7, critical = 0.9
    var body: some View {
        GeometryReader { g in Capsule().fill(look.track).overlay(alignment: .leading) { Capsule().fill(share >= critical ? look.critical : share >= warn ? look.warning : look.accent).frame(width: g.size.width * min(1, max(0, share))) } }
            .frame(height: look.u * 0.45).clipShape(Capsule())
    }
}
struct Toggling: View {
    @Environment(\.look) var look
    var title: String
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: { Text(title).font(look.font(0.85)).lineLimit(1).fixedSize().foregroundStyle(on ? look.ink : look.ink2).padding(.horizontal, look.u * 0.5).padding(.vertical, look.u * 0.15).background(on ? look.hover : .clear, in: RoundedRectangle(cornerRadius: look.u * 0.4)).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(title)
    }
}
extension View {
    /// A note beside the pointer. The pane has no tooltip windows, so the root draws it.
    func hint(_ model: Model, _ text: @escaping (CGPoint) -> String?) -> some View {
        modifier(Hint(model: model, text: text))
    }
}
struct Hint: ViewModifier {
    let model: Model, text: (CGPoint) -> String?
    @State private var local = CGPoint.zero
    func body(content: Content) -> some View {
        content.onContinuousHover(coordinateSpace: .local) { if case let .active(p) = $0 { local = p } }
            .onContinuousHover(coordinateSpace: .named("root")) { phase in
                if case let .active(p) = phase, let t = text(local) { model.set(\.tip, Tip(text: t, at: p)) } else { model.set(\.tip, nil) }
            }
    }
}
struct OriginKey: PreferenceKey { static let defaultValue = CGPoint.zero; static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) { value = nextValue() } }

struct TipView: View {
    @Environment(\.look) var look
    var tip: Tip, room: CGSize
    @State private var size = CGSize.zero
    var body: some View {
        Text(tip.text).font(look.font(0.85)).lineLimit(8).padding(look.u * 0.6).frame(maxWidth: look.u * 26, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .background(look.surface, in: RoundedRectangle(cornerRadius: look.u * 0.5)).overlay(RoundedRectangle(cornerRadius: look.u * 0.5).strokeBorder(look.edge)).shadow(radius: look.u * 0.6, y: 2)
            .background(GeometryReader { g in Color.clear.onAppear { size = g.size }.onChange(of: g.size) { size = $1 } })
            .offset(x: max(4, min(tip.at.x + 14, room.width - size.width - 8)), y: max(4, min(tip.at.y + 14, room.height - size.height - 8))).allowsHitTesting(false)
    }
}

struct Dot: View {
    @Environment(\.look) var look
    var color: Color?, square = false
    var body: some View { RoundedRectangle(cornerRadius: square ? look.u * 0.18 : look.u).fill(color ?? look.axis).frame(width: look.u * 0.65, height: look.u * 0.65) }
}
struct TableRow: View {
    @Environment(\.look) var look
    var cells: [String], head = false
    var body: some View { HStack { ForEach(Array(cells.enumerated()), id: \.offset) { i, c in Text(c).frame(maxWidth: .infinity, alignment: i == 0 || i == 1 && cells.count == 4 ? .leading : .trailing) } }.font(look.font(0.85, head ? .semibold : .regular)).monospacedDigit().lineLimit(1) }
}
struct LogText: NSViewRepresentable {
    var text: String, id: Int, size: CGFloat, ink: NSColor
    final class Memory { var text = "", id = -1, size: CGFloat = 0, ink: NSColor? }
    func makeCoordinator() -> Memory { Memory() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), view = scroll.documentView as! NSTextView
        view.isEditable = false; view.isRichText = false; view.drawsBackground = false; scroll.drawsBackground = false; scroll.borderType = .noBorder
        view.textContainerInset = NSSize(width: 6, height: 8); view.setAccessibilityLabel("Command output")
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! NSTextView, old = context.coordinator
        let same = old.id == id && old.size == size && old.ink == ink
        if same, old.text == text { return }
        let atEnd = !same || scroll.contentView.bounds.maxY >= view.frame.height - 40
        let look: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular), .foregroundColor: ink]
        if same, !old.text.isEmpty, text.hasPrefix(old.text) { view.textStorage?.append(NSAttributedString(string: String(text.dropFirst(old.text.count)), attributes: look)) }
        else { view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: look)) }
        old.text = text; old.id = id; old.size = size; old.ink = ink
        if atEnd { view.scrollToEndOfDocument(nil) }
    }
}
