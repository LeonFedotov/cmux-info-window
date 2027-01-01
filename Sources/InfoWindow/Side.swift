// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

/// The name of what is chosen, under a card's heading, so it is clear whose numbers these are.
struct ScopeLine: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    var body: some View { Text(model.scopeName ?? "All agents").font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1) }
}
struct UsageCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    var body: some View {
        let sums = Dictionary(model.digest.columns.flatMap { $0.tokens.map { ($0.key, $0.value) } }, uniquingKeysWith: +), total = sums.values.reduce(0, +)
        Card {
            HStack { Heading(text: "Usage"); Spacer(minLength: 4); ScopeLine(model: model) }
            ScrollView { VStack(alignment: .leading, spacing: look.u * 0.75) {
                HStack(alignment: .firstTextBaseline, spacing: look.u * 0.4) { Text(Rules.compact(total)).font(look.font(1.5, .semibold)); Text("tokens written in this period").foregroundStyle(look.ink2).lineLimit(1) }
                if total > 0 {
                    GeometryReader { g in HStack(spacing: 2) { ForEach(Family.allCases.filter { (sums[$0] ?? 0) > 0 }, id: \.self) { f in RoundedRectangle(cornerRadius: 2).fill(look.color(f)).frame(width: max(2, (g.size.width - 10) * CGFloat(sums[f]!) / CGFloat(total))) } } }.frame(height: look.u * 0.55)
                    Flow(spacing: look.u * 0.9, line: look.u * 0.2) { ForEach(Family.allCases.filter { (sums[$0] ?? 0) > 0 }, id: \.self) { f in HStack(spacing: look.u * 0.35) { Dot(color: look.color(f), square: true); Text("\(f.title) \(Rules.compact(sums[f]!))") } } }.font(look.font(0.85)).foregroundStyle(look.ink2)
                }
                ForEach(model.limitsShown) { l in
                    VStack(alignment: .leading, spacing: look.u * 0.2) {
                        HStack { Text("\(l.label) limit").lineLimit(1); Spacer(); Text("\(Int(l.used.rounded()))%").fontWeight(.semibold).monospacedDigit() }
                        Meter(share: l.used / 100)
                        if let r = l.resets { Text("Resets in \(Rules.span(r.timeIntervalSince(model.now)))").font(look.font(0.82)).foregroundStyle(look.ink2) }
                    }
                }
                if model.limitsShown.isEmpty { Text(model.scope == nil ? "No limits reported." : "No limit reported for this choice.").foregroundStyle(look.ink2) }
            }.padding(.trailing, look.u * 0.4) }
        }
    }
}
struct PullsCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    func mark(_ s: Pull.State) -> (String, Color) {
        switch s { case .open: ("arrow.triangle.pull", look.good); case .draft: ("circle.dashed", look.ink2); case .merged: ("arrow.triangle.merge", look.dark ? hex(0x9887ef) : hex(0x6a4ce2)); case .closed: ("xmark.circle", look.critical); case .unknown: ("questionmark.circle", look.ink2) }
    }
    var body: some View {
        let list = model.pullsShown, open = list.filter { $0.state == .open || $0.state == .draft }.count
        Card {
            HStack { Heading(text: "Pull requests"); if !list.isEmpty { Text("\(open) open, \(list.filter { $0.state == .merged }.count) merged").font(look.font(0.85)).foregroundStyle(look.ink2) }; Spacer(minLength: 4); ScopeLine(model: model).layoutPriority(-1) }
            ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list.prefix(60)) { p in
                    let (icon, color) = mark(p.state)
                    RowButton(chosen: false) { if let url = URL(string: p.id) { model.open(url) } } content: {
                        HStack(alignment: .firstTextBaseline, spacing: look.u * 0.5) {
                            Image(systemName: icon).foregroundStyle(color)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.title.isEmpty ? p.name : p.title).lineLimit(1)
                                Text([p.state.rawValue, p.title.isEmpty ? nil : p.name, p.updated.map { Rules.ago(model.now.timeIntervalSince($0)) }].compactMap { $0 }.joined(separator: ", ")).font(look.font(0.82)).foregroundStyle(look.ink2).lineLimit(1)
                            }
                        }
                    }
                }
                if let note = model.pullNote, !note.isEmpty { Text(note).font(look.font(0.85)).foregroundStyle(look.ink2).padding(.vertical, look.u * 0.3) }
                if list.isEmpty { Text(model.pullNote == nil ? "Asking GitHub" : model.scope == nil ? "None in these repositories." : "None from this choice.").foregroundStyle(look.ink2) }
            }.padding(.trailing, look.u * 0.4) }
        }
    }
}
/// Tools beyond the agents' own. A click shows where one was used.
struct ToolsCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    static let parts: [(ToolUse.Kind, String, String)] = [(.mcp, "MCP servers", "server.rack"), (.plugin, "Plugins and skills", "puzzlepiece.extension"), (.web, "Web", "globe"), (.local, "Programs on this Mac", "terminal")]
    var body: some View {
        let sums = model.toolSums, servers = model.agents.filter { model.active($0) && model.inScope($0.agent) }.reduce(into: [String: Bool]()) { $0.merge($1.servers) { $0 || $1 } }
        Card {
            HStack { Heading(text: "Tools"); Spacer(minLength: 4); ScopeLine(model: model) }
            ScrollView { VStack(alignment: .leading, spacing: look.u * 0.7) {
                ForEach(Self.parts, id: \.1) { kind, title, icon in
                    let list = sums.filter { $0.kind == kind }
                    if !list.isEmpty {
                        HStack(spacing: look.u * 0.4) { Image(systemName: icon); Text(title); if kind == .mcp { Text("\(servers.values.filter { $0 }.count) connected") } }.font(look.font(0.82)).foregroundStyle(look.ink2)
                        Flow(spacing: look.u * 0.4, line: look.u * 0.4) { ForEach(list.prefix(kind == .local ? 24 : 40)) { t in chip(t, servers) } }
                    }
                }
                if sums.isEmpty { Text(model.past.isEmpty ? "Reading your history" : "None in this period.").foregroundStyle(look.ink2).frame(maxWidth: .infinity, alignment: .leading) }
            }.padding(.trailing, look.u * 0.4) }
        }
    }
    func chip(_ t: Model.ToolSum, _ servers: [String: Bool]) -> some View {
        let on = model.tool == t.id
        return Button { model.tool = on ? nil : t.id; model.follow = false; Task { await model.readLogs() } } label: {
            HStack(spacing: look.u * 0.35) {
                if t.kind == .mcp, let up = servers[t.name] { Dot(color: up ? look.good : look.critical) }
                Text(t.name).foregroundStyle(look.ink); Text(t.count.formatted()).foregroundStyle(look.ink2).monospacedDigit()
            }.font(look.font(0.88)).lineLimit(1).padding(.horizontal, look.u * 0.6).padding(.vertical, look.u * 0.2).background(on ? look.accent.opacity(0.25) : look.hover, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            .hint(model) { _ in ([t.name, Rules.plural(t.count, "use") + (t.failed > 0 ? ", \(t.failed) failed" : "")] + t.details.prefix(6) + (t.kind == .mcp ? [servers[t.name].map { $0 ? "Connected" : "Not connected" } ?? ""] : []) + ["Click to see where"]).filter { !$0.isEmpty }.joined(separator: "\n") }
    }
}
