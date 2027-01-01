// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

/// One session: what it is, who started it, and what it says, for watching only.
struct SessionCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    @State private var copied = false
    struct Fact: Identifiable { var id: String, value: String, go: (() -> Void)? = nil }
    var agent: Agent? {
        switch model.choice {
        case let .agent(id): model.agent(id: id)
        case let .sub(_, chat): model.agent(id: chat)
        case let .past(key): model.history.first { $0.id == key }.flatMap { model.agent(session: $0.session) }
        case .place, nil: nil
        }
    }
    var chat: PastChat? {
        if case let .past(key) = model.choice { return model.history.first { $0.id == key } }
        return agent.flatMap { a in model.history.first { $0.session == a.agent } }
    }
    var sub: Sub? { if case let .sub(id, _) = model.choice { agent?.subs.first { $0.id == id } } else { nil } }
    var facts: [Fact] {
        var list: [Fact] = []
        let harness = Rules.harness(agent?.harness ?? chat?.harness ?? "")
        if let sub {
            list.append(Fact(id: "State", value: sub.running ? "Running" : sub.state.capitalized))
            if let a = agent { list.append(Fact(id: "Started by", value: a.title) { model.select(.agent(a.id)) }) }
            return list + [Fact(id: "Tool", value: harness)]
        }
        list.append(Fact(id: "Model", value: agent.map { Rules.model($0.model) + ($0.effort.map { ", \($0) effort" } ?? "") } ?? harness))
        list.append(Fact(id: "Tool", value: harness))
        let folder = agent?.folder ?? chat?.folder ?? "", branch = agent.flatMap { model.git[$0.folder]?.branch ?? $0.branch }
        list.append(Fact(id: "Project", value: (folder as NSString).lastPathComponent + (branch.map { " on \($0)" } ?? "")))
        if let born = agent?.created ?? chat?.created { list.append(Fact(id: "Started", value: "\(born.formatted(dayMonth)), \(born.formatted(clock))")) }
        if let a = agent {
            if let by = a.startedBy { list.append(Fact(id: "Started by", value: model.agent(id: by)?.title ?? "An agent no longer listed", go: model.agent(id: by) == nil ? nil : { model.select(.agent(by)) })) }
            else if let from = a.forkedFrom { list.append(Fact(id: "Forked from", value: model.agent(id: from)?.title ?? "A chat no longer listed", go: model.agent(id: from) == nil ? nil : { model.select(.agent(from)) })) }
            else { list.append(Fact(id: "Started by", value: a.starter == "script" ? "A script" : "You")) }
            list.append(Fact(id: "Turns", value: a.turns.formatted()))
            if model.period.isLive, let n = a.tokens { list.append(Fact(id: "Tokens in 24 h", value: Rules.compact(n))) }
            if model.period.isLive, let used = a.context, let size = a.window { list.append(Fact(id: "Context", value: "\(Rules.compact(used)) of \(Rules.compact(size))")) }
            if !a.subs.isEmpty { list.append(Fact(id: "Subagents", value: "\(a.subs.filter(\.running).count) running, \(a.subs.filter { !$0.running }.count) finished")) }
            if let end = a.ended { list.append(Fact(id: "Last turn", value: end.capitalized)) }
        } else if let n = chat?.messages { list.append(Fact(id: "Messages", value: n.formatted())) }
        if let m = (agent?.agent ?? chat?.session).flatMap({ model.digest.minutes[$0] }) { list.append(Fact(id: "Active in this period", value: Rules.span(Double(m) * 60))) }
        return list
    }
    var body: some View { if case let .place(id) = model.choice { PlaceCard(model: model, id: id) } else { session } }
    @ViewBuilder var session: some View {
        let running = sub.map(\.running) ?? (agent?.state == .working), live = model.period.isLive
        Card {
            HStack(spacing: look.u * 0.6) {
                MarkView(model: agent?.model, harness: agent?.harness ?? chat?.harness ?? "", size: 1.5)
                Text(sub?.title ?? agent?.title ?? chat?.title ?? "Session").font(look.font(1.2, .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if let link = agent?.link.flatMap(URL.init(string:)) { Pill(title: sub == nil ? "Open chat" : "Open its chat", strong: true) { model.open(link) } }
                else if let chat { Pill(title: copied ? "Copied" : "Copy resume command", strong: true) { model.copy("cmux acp chats open \(chat.id)"); copied = true } }
                Button { model.select(nil) } label: { Image(systemName: "xmark").font(look.font(0.9, .semibold)).foregroundStyle(look.ink2).frame(width: look.u * 1.8, height: look.u * 1.8).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close session").keyboardShortcut(.cancelAction)
            }
            Flow(spacing: look.u * 1.4, line: look.u * 0.5) {
                ForEach(facts) { f in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(f.id).font(look.font(0.8)).foregroundStyle(look.ink2)
                        if let go = f.go { Button(action: go) { Text(f.value).underline() }.buttonStyle(.plain) } else { Text(f.value) }
                    }.lineLimit(1).font(look.font(0.95))
                }
            }
            HStack(spacing: look.u * 0.5) {
                if live { Dot(color: running ? look.good : nil) }
                Text(!live ? "What it said from \(spell(model.window)), read-only" : running ? "Live, read-only. Watching never reaches the agent." : "Latest messages, read-only").font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1)
            }
            stream
        }.id(model.choice.map { "\($0)" } ?? "")
    }
    var stream: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: look.u * 0.8) {
                ForEach(model.entries) { EntryView(entry: $0) }
                if model.entries.isEmpty { Text(model.reading ? "Reading" : model.period.isLive ? "Nothing to show from this session." : "It said nothing in this period.").foregroundStyle(look.ink2) }
            }.padding(look.u * 0.8).frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .background(look.well, in: RoundedRectangle(cornerRadius: look.u * 0.5)).overlay(RoundedRectangle(cornerRadius: look.u * 0.5).strokeBorder(look.edge)).clipShape(RoundedRectangle(cornerRadius: look.u * 0.5))
    }
}
/// A workspace: its agents, what each said last, and the whole of their work.
struct PlaceCard: View {
    @ObservedObject var model: Model
    let id: String
    @Environment(\.look) var look
    var body: some View {
        let agents = model.agents(in: id).filter(model.active).sorted { ($0.state.rawValue, $1.updated) < ($1.state.rawValue, $0.updated) }, branches = Set(agents.compactMap { a in (model.git[a.folder]?.branch ?? a.branch).map { "\(a.project) on \($0)" } }).sorted()
        Card {
            HStack(spacing: look.u * 0.6) {
                Image(systemName: "rectangle.stack").font(look.font(1.2)).foregroundStyle(look.ink2)
                Text(model.place(id)?.name ?? "Workspace").font(look.font(1.2, .semibold)).lineLimit(1); Spacer(minLength: 4)
                Button { model.select(nil) } label: { Image(systemName: "xmark").font(look.font(0.9, .semibold)).foregroundStyle(look.ink2).frame(width: look.u * 1.8, height: look.u * 1.8).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close workspace").keyboardShortcut(.cancelAction)
            }
            Flow(spacing: look.u * 1.4, line: look.u * 0.5) {
                fact("Agents", "\(agents.count), \(agents.filter { $0.state == .working }.count) working")
                fact("Active in this period", Rules.span(Double(agents.compactMap { model.digest.minutes[$0.agent] ?? model.digest.minutes[$0.id] }.reduce(0, +)) * 60))
                fact("Tokens written", Rules.compact(model.digest.columns.map(\.total).reduce(0, +)))
                fact("Working in", branches.isEmpty ? "No folder" : branches.prefix(3).joined(separator: ", "))
            }
            Text("What each said last").font(look.font(0.85)).foregroundStyle(look.ink2)
            ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(agents) { a in RowButton(chosen: false) { model.select(.agent(a.id)) } content: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: look.u * 0.5) { Dot(color: a.state == .working ? look.good : a.state == .input ? look.warning : nil); MarkView(model: a.model, harness: a.harness); Text(a.title).fontWeight(.medium).lineLimit(1); Spacer(minLength: 4); Text(a.state == .idle ? Rules.ago(model.now.timeIntervalSince(a.updated)) : a.state == .input ? "Waiting for you" : "Working").foregroundStyle(look.ink2).fixedSize() }
                        Text([a.last, model.history.first { $0.session == a.agent }?.preview ?? "", a.step, "Nothing yet"].first { !$0.isEmpty }!).foregroundStyle(look.ink2).lineLimit(3)
                    }
                } }
            }.padding(.trailing, look.u * 0.6) }
        }
    }
    func fact(_ name: String, _ value: String) -> some View { VStack(alignment: .leading, spacing: 0) { Text(name).font(look.font(0.8)).foregroundStyle(look.ink2); Text(value).font(look.font(0.95)) }.lineLimit(1) }
}
struct EntryView: View {
    let entry: Entry
    @Environment(\.look) var look
    @State private var open = false
    func rich(_ s: String) -> AttributedString { (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s) }
    var body: some View {
        switch entry.kind {
        case .person:
            VStack(alignment: .leading, spacing: 2) { label("Prompt"); Text(entry.text.trimmingCharacters(in: .whitespacesAndNewlines)).lineLimit(open ? nil : 8) }
                .padding(look.u * 0.6).frame(maxWidth: .infinity, alignment: .leading).background(look.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: look.u * 0.5)).onTapGesture { open.toggle() }
        case .agent: Text(rich(String(Rules.prose(entry.text).suffix(6000)))).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        case .thought: Text(Rules.line(entry.text)).italic().foregroundStyle(look.ink2).lineLimit(open ? nil : 2).onTapGesture { open.toggle() }
        case .note: Text(entry.text).foregroundStyle(look.ink2)
        case .tool:
            VStack(alignment: .leading, spacing: look.u * 0.25) {
                HStack(spacing: look.u * 0.5) {
                    Image(systemName: entry.isRunning ? "circle.dotted" : entry.status == "failed" ? "xmark.circle.fill" : "checkmark.circle").foregroundStyle(entry.isRunning ? look.good : entry.status == "failed" ? look.critical : look.ink2)
                    Text(entry.title).fontWeight(.medium).lineLimit(1); Spacer(minLength: 4)
                    if let at = entry.at { Text(at, format: clock).font(look.font(0.82)).foregroundStyle(look.ink2).monospacedDigit() }
                }
                if !entry.command.isEmpty, open || entry.isRunning { mono(entry.command, 4) }
                let lines = entry.output.split(separator: "\n", omittingEmptySubsequences: false).suffix(open ? 200 : entry.isRunning ? 8 : 0)
                if !lines.isEmpty { mono(lines.joined(separator: "\n"), nil) }
            }.contentShape(Rectangle()).onTapGesture { open.toggle() }.accessibilityAddTraits(.isButton).accessibilityHint("Shows its command and output")
        }
    }
    func label(_ s: String) -> some View { Text(s).font(look.font(0.8, .semibold)).foregroundStyle(look.ink2) }
    func mono(_ s: String, _ most: Int?) -> some View { Text(s).font(.system(size: look.u * 0.84, design: .monospaced)).foregroundStyle(look.ink2).lineLimit(most).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
}
/// Lays facts out in lines, as words are.
struct Flow: Layout {
    var spacing: CGFloat, line: CGFloat
    func place(_ width: CGFloat, _ views: Subviews) -> ([CGPoint], CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        for v in views {
            let size = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += tall + line; tall = 0 }
            points.append(CGPoint(x: x, y: y)); x += size.width + spacing; tall = max(tall, size.height)
        }
        return (points, CGSize(width: width, height: y + tall))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 600, subviews).1 }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(bounds.width, subviews).0) { v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}
