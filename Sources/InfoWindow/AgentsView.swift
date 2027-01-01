// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import InfoCore
import SwiftUI

/// One list: what runs, by workspace, then every earlier chat as far back as the records go.
struct AgentsCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    @State private var count = 40
    func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View { Button(action: action) { Image(systemName: name).font(look.font(0.9)).foregroundStyle(look.ink2).frame(width: look.u * 1.7, height: look.u * 1.5).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(label).hint(model) { _ in label } }
    var body: some View {
        Card {
            HStack(spacing: look.u * 0.3) {
                Heading(text: "Agents"); Spacer(minLength: 4)
                SearchField(prompt: "Search every chat", text: $model.search).frame(maxWidth: look.u * 15)
                icon("rectangle.expand.vertical", "Open all folds") { model.foldAll(open: true) }
                icon("rectangle.compress.vertical", "Close all folds") { model.foldAll(open: false) }
                Menu {
                    Picker("Group", selection: $model.byPlace) { Text("Group by workspace").tag(true); Text("Group by who started whom").tag(false) }.pickerStyle(.inline)
                    Picker("Earlier chats", selection: $model.harness) { Text("Earlier chats: all tools").tag(String?.none); ForEach(Array(Set(model.history.map { Rules.harness($0.harness) })).sorted(), id: \.self) { Text("Earlier chats: \($0)").tag(String?.some($0)) } }.pickerStyle(.inline)
                    Button("Folds follow what is active") { model.folds = [:]; model.everyFold = nil }
                } label: { Image(systemName: "line.3.horizontal.decrease").foregroundStyle(look.ink2) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("List options")
            }
            if let name = model.scopeName { // the filter on everything lives here, where it was chosen
                HStack(spacing: look.u * 0.5) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill").foregroundStyle(look.accent)
                    Text("Everything shows only \(name)").lineLimit(1); Spacer(minLength: 4)
                    Button { model.select(nil) } label: { Text("Show all").underline() }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                }.font(look.font(0.9)).padding(.horizontal, look.u * 0.7).padding(.vertical, look.u * 0.35).background(look.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: look.u * 0.5))
            }
            let rows = model.search.isEmpty ? model.tree : [], chats = model.earlierChats
            ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { TreeRowView(model: model, row: $0) }
                if !chats.isEmpty { Text(model.search.isEmpty ? "Earlier" : "Found \(chats.count)").font(look.font(0.85, .semibold)).foregroundStyle(look.ink2).padding(.top, look.u * 0.9).padding(.leading, look.u * 0.5) }
                ForEach(Array(chats.prefix(count).enumerated()), id: \.element.id) { i, c in
                    if i == 0 || !Calendar.current.isDate(c.updated, inSameDayAs: chats[i - 1].updated) { Text(Calendar.current.isDateInToday(c.updated) ? "Today" : c.updated.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(look.font(0.82)).foregroundStyle(look.ink2).padding(.top, look.u * 0.6).padding(.leading, look.u * 0.5) }
                    chatRow(c).onAppear { if i >= min(count, chats.count) - 8, count < chats.count { count += 40 }; model.reached(c.updated) }
                }
                if rows.isEmpty, chats.isEmpty { Text(!model.loaded ? "Loading" : "Nothing in this period.").foregroundStyle(look.ink2) }
            }.padding(.trailing, look.u * 0.6) }
        }
    }
    @ViewBuilder func chatRow(_ c: PastChat) -> some View {
                let open = model.isOpen(c), agent = model.agent(session: c.session)
                RowButton(chosen: model.choice == .past(c.id) || agent.map { model.choice == .agent($0.id) } == true) { model.select(session: c.session) } content: {
                    HStack(spacing: look.u * 0.6) {
                        MarkView(model: agent?.model, harness: c.harness)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack { Text(model.name(c)).fontWeight(.medium).lineLimit(1); Spacer(minLength: 4); Text(Calendar.current.isDateInToday(c.updated) ? c.updated.formatted(clock) : c.updated.formatted(dayMonth)).foregroundStyle(look.ink2).monospacedDigit().fixedSize() }
                            Text([Rules.harness(c.harness), c.project, c.messages.map { Rules.plural($0, "message") }, open ? "open in cmux" : nil].compactMap { $0 }.joined(separator: ", ")).font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1)
                        }
                    }
                }
    }
}
struct SearchField: View {
    @Environment(\.look) var look
    var prompt: String
    @Binding var text: String
    var body: some View { TextField(prompt, text: $text).textFieldStyle(.plain).font(look.font(0.88)).padding(.horizontal, look.u * 0.6).padding(.vertical, look.u * 0.25).background(look.hover, in: RoundedRectangle(cornerRadius: look.u * 0.4)).accessibilityIdentifier(prompt) }
}
struct RowButton<Content: View>: View {
    @Environment(\.look) var look
    var chosen: Bool, action: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        Button(action: action) {
            content.padding(.horizontal, look.u * 0.5).padding(.vertical, look.u * 0.45).frame(maxWidth: .infinity, alignment: .leading)
                .background(chosen ? look.hover : .clear, in: RoundedRectangle(cornerRadius: look.u * 0.5)).overlay(alignment: .leading) { if chosen { Capsule().fill(look.accent).frame(width: 2) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
struct TreeRowView: View {
    @ObservedObject var model: Model
    let row: TreeRow
    @Environment(\.look) var look
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<row.depth, id: \.self) { _ in Rectangle().fill(look.axis).frame(width: 1).padding(.leading, look.u * 0.75).padding(.trailing, look.u * 0.75) }
            Group {
                if case .place = row.item { chevron }
                else if case .agent = row.item, row.children > 0 {
                    Button { model.fold(row.id, open: !row.open) } label: { Image(systemName: row.open ? "chevron.down" : "chevron.right").font(look.font(0.7, .semibold)).foregroundStyle(look.ink2).frame(width: look.u * 1.2, height: look.u * 1.4).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(row.open ? "Hide what it started" : "Show what it started")
                } else { Color.clear.frame(width: look.u * 1.2, height: 1) }
            }.padding(.top, look.u * 0.4)
            switch row.item {
            case let .place(p, working, waiting, count): RowButton(chosen: model.choice == .place(p.id)) { model.select(model.choice == .place(p.id) ? nil : .place(p.id)) } content: {
                HStack(spacing: look.u * 0.5) {
                    Image(systemName: p == .none ? "rectangle.dashed" : "rectangle.stack").foregroundStyle(look.ink2)
                    if model.renaming == "place/\(p.id)" { RenameField(name: p.name) { model.rename(p, to: $0) } cancel: { model.renaming = nil } } else { Text(p.name).font(look.font(1, .semibold)).lineLimit(1) }; Spacer(minLength: 4)
                    if waiting > 0 { Dot(color: look.warning); Text("\(waiting) waiting") }
                    if working > 0 { Dot(color: look.good); Text("\(working) working") }
                    Text(Rules.plural(count, "agent")).foregroundStyle(look.ink2)
                }.font(look.font(0.85)).lineLimit(1)
            }.contextMenu {
                if p != .none { Button("Rename workspace…") { model.renaming = "place/\(p.id)" } }
                Button("Show only this") { model.select(.place(p.id)) }
                Button(row.open ? "Close fold" : "Open fold") { model.fold(row.id, open: !row.open) }
            }
            case let .agent(a): RowButton(chosen: model.choice == .agent(a.id)) { model.select(model.choice == .agent(a.id) ? nil : .agent(a.id)) } content: { AgentRow(model: model, agent: a, fork: row.fork) }.contextMenu { AgentMenu(model: model, agent: a) }
            case let .sub(s, chat): RowButton(chosen: model.choice == .sub(s.id, chat: chat)) { model.select(.sub(s.id, chat: chat)) } content: {
                HStack(spacing: look.u * 0.6) { Dot(color: s.running && model.period.isLive ? look.good : nil); Text(s.title.isEmpty ? "Subagent" : s.title).lineLimit(1); Spacer(minLength: 4); Text(!model.period.isLive ? "Subagent" : s.running ? "Subagent, running" : "Subagent, \(s.state)").font(look.font(0.85)).foregroundStyle(look.ink2).fixedSize() }
            }
            case let .more(n, chat): Button { if row.open { model.finished.remove(chat) } else { model.finished.insert(chat) } } label: { Text(row.open ? "Hide finished subagents" : "Show \(Rules.plural(n, "finished subagent"))").font(look.font(0.85)).foregroundStyle(look.ink2).underline().padding(look.u * 0.5).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }
    }
}
extension TreeRowView {
    var chevron: some View {
        Button { model.fold(row.id, open: !row.open) } label: { Image(systemName: row.open ? "chevron.down" : "chevron.right").font(look.font(0.7, .semibold)).foregroundStyle(look.ink2).frame(width: look.u * 1.2, height: look.u * 1.4).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(row.open ? "Hide its agents" : "Show its agents")
    }
}
struct AgentRow: View {
    @ObservedObject var model: Model
    let agent: Agent, fork: Bool
    @Environment(\.look) var look
    var body: some View {
        let git = model.git[agent.folder], branch = git?.branch ?? agent.branch, live = model.period.isLive, busy = live && agent.state != .idle
        VStack(alignment: .leading, spacing: look.u * 0.3) {
            HStack(spacing: look.u * 0.6) {
                Dot(color: !live ? nil : agent.state == .working ? look.good : agent.state == .input ? look.warning : agent.state == .failed ? look.critical : nil)
                MarkView(model: agent.model, harness: agent.harness)
                Group { if model.renaming == agent.id { RenameField(name: agent.title) { model.rename(agent, to: $0) } cancel: { model.renaming = nil } } else { Text(agent.title).font(look.font(busy ? 1.1 : 1, busy ? .semibold : .medium)).lineLimit(1) } }.frame(maxWidth: .infinity, alignment: .leading)
                Group { if live, agent.state == .working, let since = agent.since { Ticking(since: since) } else { Text(status(live)) } }.foregroundStyle(look.ink2).monospacedDigit().lineLimit(1).fixedSize()
            }
            if busy { Text([agent.step, agent.last, "Thinking"].first { !$0.isEmpty }!).lineLimit(1) }
            HStack(spacing: look.u * 0.5) {
                Chip { Dot(color: look.color(agent.family), square: true); Text((["Claude", "Codex"].contains(Rules.harness(agent.harness)) ? "" : Rules.harness(agent.harness) + ", ") + Rules.model(agent.model) + (agent.effort.map { ", \($0)" } ?? "")) }.fixedSize()
                Chip { Text(branch.map { "\(agent.project) on \($0)" } ?? agent.project).truncationMode(.middle); if live, let s = git?.summary, !s.isEmpty { Text(s).fixedSize() } }
                    .hint(model) { _ in ([agent.folder, "Branch \(branch ?? "unknown")", git?.summary ?? ""].filter { !$0.isEmpty }).joined(separator: "\n") }
                if live { ContextMeter(agent: agent, model: model) } // a figure for now, not for the past
                let extra = [fork ? "Fork" : nil, live && agent.background > 0 ? "\(agent.background) in background" : nil].compactMap { $0 }
                if !extra.isEmpty { Text(extra.joined(separator: ", ")).font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1) }
            }
        }
    }
    func status(_ live: Bool) -> String {
        if !live { return (model.digest.minutes[agent.agent] ?? model.digest.minutes[agent.id]).map { "\(Rules.span(Double($0) * 60)) active" } ?? "" }
        switch agent.state {
        case .input: return "Waiting for you"
        case .failed: return "Failed"
        case .working: return "Working"
        case .idle: return Rules.ago(model.now.timeIntervalSince(agent.updated))
        }
    }
}
struct AgentMenu: View {
    let model: Model, agent: Agent
    var body: some View {
        if let link = agent.link.flatMap(URL.init(string:)) { Button("Open chat") { model.open(link) } }
        Button("Rename session…") { model.renaming = agent.id }
        Button("Show only this") { model.select(.agent(agent.id)) }
        Divider()
        Button("Show folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: agent.folder) }
        Button("Copy folder path") { model.copy(agent.folder) }
        Button("Copy session id") { model.copy(agent.agent) }
        if let pull = agent.pulls.last, let url = URL(string: pull) { Button("Open latest pull request") { model.open(url) } }
    }
}
struct RenameField: View {
    @State var name: String
    let done: (String) -> Void, cancel: () -> Void
    @FocusState private var focused: Bool
    init(name: String, done: @escaping (String) -> Void, cancel: @escaping () -> Void) { _name = State(initialValue: name); self.done = done; self.cancel = cancel }
    var body: some View { TextField("Name", text: $name).textFieldStyle(.roundedBorder).focused($focused).onAppear { focused = true }.onSubmit { done(name) }.onExitCommand(perform: cancel).accessibilityIdentifier("rename") }
}
struct ContextMeter: View {
    let agent: Agent, model: Model
    @Environment(\.look) var look
    var body: some View {
        if let used = agent.context, let window = agent.window, window > 0 {
            let share = Double(used) / Double(window)
            HStack(spacing: look.u * 0.4) { Meter(share: share, warn: 0.75).frame(width: look.u * 4.5); Text("\(Int((share * 100).rounded()))% of \(Rules.compact(window))").font(look.font(0.85)).foregroundStyle(look.ink2).monospacedDigit().fixedSize() }
                .hint(model) { _ in "\(used.formatted()) of \(window.formatted()) tokens in context" }
        }
    }
}
