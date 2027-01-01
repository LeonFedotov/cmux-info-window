// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

struct LogsCard: View {
    @ObservedObject var model: Model
    var wide: Bool
    @Environment(\.look) var look
    func status(_ s: LogStream) -> String { s.state == .running ? "Running" : s.exit.map { $0 == 0 ? "Finished" : "Exit \($0)" } ?? (s.state == .failed ? "Failed" : "Finished") }
    var body: some View {
        let shown = model.shown
        Card {
            let head = wide ? AnyLayout(HStackLayout(spacing: look.u * 0.6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: look.u * 0.5))
            head {
                HStack { Heading(text: model.scopeName.flatMap { model.logsFollowChoice ? "Commands of \($0)" : nil } ?? "Command logs"); Text(shown.count >= 300 ? "newest 300" : shown.count.formatted()).font(look.font(0.85)).foregroundStyle(look.ink2); Spacer() }
                HStack(spacing: look.u * 0.6) {
                SearchField(prompt: "Search commands", text: $model.logSearch).frame(minWidth: look.u * 8, maxWidth: look.u * 14)
                if model.choice == nil || !model.logsFollowChoice { Picker("Show logs from", selection: Binding(get: { model.who }, set: { model.choose($0) })) {
                    Text("All agents").tag(String?.none)
                    ForEach(Array(Set((model.streams + model.past).compactMap(\.agent) + [model.who].compactMap { $0 })).sorted(), id: \.self) { id in Text(model.title(id) ?? "Other agent").tag(String?.some(id)) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: look.u * 12).fixedSize() }
                if let id = model.tool { Pill(title: "\(id.components(separatedBy: "/").last ?? id)  ✕") { model.tool = nil; Task { await model.readLogs() } } }
                if model.choice != nil { Toggling(title: "Only this", on: Binding(get: { model.logsFollowChoice }, set: { model.logsFollowChoice = $0; Task { await model.readLogs() } })) }
                if model.period.isLive { Toggling(title: "Follow newest", on: $model.follow) }
                }
            }
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: look.u)) : AnyLayout(VStackLayout(alignment: .leading, spacing: look.u))
            layout {
                ScrollView { LazyVStack(spacing: 2) {
                    ForEach(shown) { s in row(s) }
                    if shown.isEmpty { Text(model.logSearch.isEmpty ? "No commands in this period." : "No commands match.").foregroundStyle(look.ink2).frame(maxWidth: .infinity, alignment: .leading) }
                }.padding(.trailing, look.u * 0.4) }.frame(maxWidth: wide ? look.u * 19 : .infinity, maxHeight: wide ? .infinity : look.u * 10)
                VStack(alignment: .leading, spacing: look.u * 0.5) {
                    HStack { Text(model.current?.name ?? "No command yet").fontWeight(.semibold).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); if let s = model.current { HStack(spacing: 0) { Text("\(status(s)), "); if s.state == .running { Ticking(since: s.started) } else { Text(Rules.timer(s.last.timeIntervalSince(s.started))) }; Text(", \(Rules.plural(s.lines, "line"))") }.foregroundStyle(look.ink2).monospacedDigit().fixedSize() } }
                    if let s = model.current { Text(s.command.isEmpty ? s.path : s.command).font(.system(size: look.u * 0.85, design: .monospaced)).foregroundStyle(look.ink2).lineLimit(3).textSelection(.enabled) }
                    LogText(text: model.logText.isEmpty ? (model.current?.state == .running ? "Running. Nothing printed yet." : "This command printed nothing.") : model.logText, id: model.selected ?? 0, size: look.u * 0.88, ink: NSColor(look.ink))
                        .background(look.well, in: RoundedRectangle(cornerRadius: look.u * 0.5)).overlay(RoundedRectangle(cornerRadius: look.u * 0.5).strokeBorder(look.edge)).clipShape(RoundedRectangle(cornerRadius: look.u * 0.5))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
    func row(_ s: LogStream) -> some View {
        RowButton(chosen: s.id == model.selected) { model.pick(s.id) } content: {
            HStack(alignment: .firstTextBaseline, spacing: look.u * 0.6) {
                Dot(color: s.state == .running ? look.good : s.state == .failed ? look.critical : nil)
                VStack(alignment: .leading, spacing: 1) {
                    HStack { Text(s.name).lineLimit(1); Spacer(minLength: 4); Group { if s.state == .running { Ticking(since: s.started) } else { Text(when(s.last)) } }.font(look.font(0.82)).foregroundStyle(look.ink2).monospacedDigit().fixedSize() }
                    Text("\(model.title(s.agent) ?? (s.agent == nil ? s.path.replacingOccurrences(of: "/private/tmp/", with: "") : "Other agent")), \(status(s).lowercased())").font(look.font(0.82)).foregroundStyle(look.ink2).lineLimit(1)
                }
            }
        }.accessibilityIdentifier("log-\(s.id)")
    }
    func when(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? d.formatted(clock) : "\(d.formatted(dayMonth)), \(d.formatted(clock))" }
}
