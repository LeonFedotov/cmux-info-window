// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: Model
    @Environment(\.colorScheme) var scheme
    var body: some View {
        GeometryReader { g in
            let u = min(28, max(12, g.size.width / 125)), look = Look(dark: scheme == .dark, u: u), wide = g.size.width >= 1200 && g.size.height >= 700
            Group {
                if wide {
                    let room = g.size.height - u * 13.4, width = g.size.width - u * 2.4, chosen = model.choice != nil, several = (model.scope?.count ?? 0) > 2
                    VStack(spacing: 0) {
                        VStack(spacing: u * 0.8) {
                            if model.tells { StoryHeader(model: model).frame(height: u * 5) } else { Header(model: model, tiles: true).frame(height: u * 5) }
                            StripBar(model: model, wide: true).frame(height: u * 3.4)
                        }.padding(.horizontal, u * 1.2).padding(.top, u).padding(.bottom, u * 0.7)
                            .background(look.surface.shadow(.drop(color: .black.opacity(look.dark ? 0.7 : 0.2), radius: u * 0.8, y: u * 0.25))).zIndex(1)
                        if model.page == .motion {
                            HStack(spacing: u) { MotionView(model: model); if chosen { SessionCard(model: model).frame(width: width * 0.34) } }.padding(u * 1.2)
                        } else {
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: u * 1.1) {
                                    VStack(spacing: u) { AgentsCard(model: model).frame(height: (room - u) * 0.6); LogsCard(model: model, wide: true) }.frame(width: max(u * 40, width * 0.38))
                                    if chosen { SessionCard(model: model).frame(width: max(u * 36, width * 0.34)) }
                                    VStack(spacing: u) {
                                        ZoomCard(model: model).frame(height: (room - u * 2) * (chosen && !several ? 0.3 : 0.4))
                                        TimelineCard(model: model).frame(height: (room - u * 2) * (chosen && !several ? 0.25 : 0.33))
                                        ColumnsCard(model: model)
                                    }.frame(width: max(u * 42, width * 0.39))
                                    FilesCard(model: model).frame(width: max(u * 20, width * 0.2))
                                    VStack(spacing: u) {
                                        UsageCard(model: model).frame(height: (room - u * 2) * 0.34)
                                        PullsCard(model: model).frame(height: (room - u * 2) * 0.3)
                                        ToolsCard(model: model)
                                    }.frame(width: max(u * 20, width * 0.2))
                                }.frame(height: room).padding(.horizontal, u * 1.2).padding(.top, u * 1.1).padding(.bottom, u * 1.3)
                            }.scrollClipDisabled()
                        }
                    }
                } else {
                    ScrollView { VStack(spacing: u) {
                        Header(model: model, tiles: false)
                        StripBar(model: model, wide: false)
                        if model.page == .motion {
                            MotionView(model: model).frame(height: max(u * 34, g.size.height * 0.62))
                            if model.choice != nil { SessionCard(model: model).frame(height: u * 40) }
                        } else {
                            AgentsCard(model: model).frame(height: u * 30)
                            if model.choice != nil { SessionCard(model: model).frame(height: u * 40) }
                            LogsCard(model: model, wide: g.size.width >= 700).frame(height: u * 34)
                            ZoomCard(model: model).frame(height: u * 20)
                            TimelineCard(model: model).frame(height: u * 18)
                            ColumnsCard(model: model).frame(height: u * 15)
                            UsageCard(model: model).frame(height: u * 20)
                            PullsCard(model: model).frame(height: u * 18)
                            FilesCard(model: model).frame(height: u * 24)
                            ToolsCard(model: model).frame(height: u * 22)
                        }
                    }.padding(u) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .topLeading) { if let peek = model.peek { PeekView(file: peek.file, at: peek.at, room: g.size) } else if let tip = model.tip { TipView(tip: tip, room: g.size) } }
            .overlay(alignment: .bottom) { if let note = model.notice { Text(note).padding(.horizontal, u).padding(.vertical, u * 0.5).background(look.surface, in: Capsule()).overlay(Capsule().strokeBorder(look.edge)).shadow(radius: u * 0.6).padding(.bottom, u * 1.5) } }
            .coordinateSpace(name: "root").foregroundStyle(look.ink).font(look.font()).environment(\.look, look)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Header: View {
    @ObservedObject var model: Model
    var tiles: Bool
    @Environment(\.look) var look
    var headline: String {
        if !model.period.isLive { return "\(Rules.plural(model.activeCount, "agent")) \(model.activeCount == 1 ? "was" : "were") active" }
        let failed = model.agents.filter { $0.state == .failed }.count
        if !model.waiting.isEmpty { return "\(Rules.plural(model.waiting.count, "agent")) \(model.waiting.count == 1 ? "needs" : "need") you" }
        if failed > 0 { return "\(Rules.plural(failed, "agent")) failed" }
        if !model.working.isEmpty { return "\(Rules.plural(model.working.count, "agent")) working" }
        return model.loaded ? "All quiet" : "Loading"
    }
    var line: String {
        if let problem = model.problem { return problem }
        if !model.period.isLive { return "\(spell(model.window)), \(Rules.plural(model.commandCount, "command"))" }
        return "\(model.working.count) working, \(model.waiting.count) waiting for you, \(Rules.plural(model.running.count, "live log"))"
    }
    func values(_ of: @escaping (Sample) -> Double) -> [Double?] { let w = model.window; return SampleStore.line(model.samples, from: w.from, to: w.to, count: 60, of) }
    func number(_ of: (Sample) -> Double) -> Double? {
        if model.period.isLive { return model.samples.last.map(of) }
        let w = model.window, inside = model.samples.filter { $0.at >= w.from && $0.at <= w.to }
        return inside.isEmpty ? nil : inside.map(of).reduce(0, +) / Double(inside.count)
    }
    var body: some View {
        HStack(spacing: look.u * 2.4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(look.font(2.2, .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                Text(line).foregroundStyle(look.ink2).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            if tiles {
                HStack(spacing: look.u * 1.6) {
                    Tile(label: "Log lines a minute", value: number(\.lines).map { Rules.compact(Int($0)) }, values: values(\.lines), top: nil)
                    if model.period.isLive, !model.cores.isEmpty { Cores(busy: model.cores, all: model.samples.last?.cpu ?? 0) } else { Tile(label: "Processor", value: number(\.cpu).map { "\(Int($0))%" }, values: values(\.cpu), top: 100) }
                    if model.period.isLive, model.ram.used > 0 {
                        Tile(label: "Memory of \(Rules.bytes(model.ram.all))", value: Rules.bytes(model.ram.used), values: values(\.memory), top: 100)
                        Tile(label: "Network, a second", value: Rules.bytes((model.net.last?.down ?? 0) + (model.net.last?.up ?? 0)), values: model.net.map { $0.down + $0.up }, top: nil)
                            .hint(model) { _ in "In \(Rules.bytes(model.net.last?.down ?? 0)) a second\nOut \(Rules.bytes(model.net.last?.up ?? 0)) a second" }
                    } else { Tile(label: "Memory pressure", value: number(\.memory).map { "\(Int($0))%" }, values: values(\.memory), top: 100) }
                }.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(model.now, format: clock).font(look.font(2.2, .semibold)).monospacedDigit()
                Text(model.now, format: .dateTime.weekday(.wide).day().month(.wide))
            }.lineLimit(1).fixedSize().padding(.leading, look.u * 5).padding(.trailing, look.u * 0.9).padding(.vertical, look.u * 0.25).sky(model, look)
        }
    }
}
/// One bar for each core.
struct Cores: View {
    @Environment(\.look) var look
    var busy: [Double], all: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Processor, \(busy.count) cores").font(look.font(0.9)).foregroundStyle(look.ink2)
            Text("\(Int(all))%").font(look.font(1.5, .semibold)).frame(height: look.u * 1.8)
            Canvas { c, size in
                let slot = size.width / CGFloat(busy.count), w = max(1.5, slot - 2)
                for (i, v) in busy.enumerated() {
                    let x = CGFloat(i) * slot, h = max(1.5, size.height * CGFloat(v / 100))
                    c.fill(Path(roundedRect: CGRect(x: x, y: 0, width: w, height: size.height), cornerRadius: 1.5), with: .color(look.hover))
                    c.fill(Path(roundedRect: CGRect(x: x, y: size.height - h, width: w, height: h), cornerRadius: 1.5), with: .color(v > 90 ? look.critical : v > 70 ? look.warning : look.accent))
                }
            }.frame(height: look.u * 1.3).accessibilityLabel("Use of each core: " + busy.map { "\(Int($0))%" }.joined(separator: ", "))
        }.lineLimit(1).frame(width: max(look.u * 8.4, CGFloat(busy.count) * look.u * 0.62), alignment: .leading)
    }
}
struct Tile: View {
    @Environment(\.look) var look
    var label: String, value: String?, values: [Double?], top: Double?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(look.font(0.9)).foregroundStyle(look.ink2)
            Text(value ?? "No record").font(look.font(value == nil ? 1 : 1.5, .semibold)).foregroundStyle(value == nil ? look.ink2 : look.ink).frame(height: look.u * 1.8)
            Canvas { c, size in
                let most = max(top ?? 0, values.compactMap { $0 }.max() ?? 1, 1), step = size.width / CGFloat(max(1, values.count - 1))
                var line = Path(), open = false
                for (i, v) in values.enumerated() {
                    guard let v else { open = false; continue } // a gap is time nobody recorded
                    let p = CGPoint(x: CGFloat(i) * step, y: size.height - 2 - CGFloat(v / most) * (size.height - 5))
                    if open { line.addLine(to: p) } else { line.move(to: p); line.addLine(to: CGPoint(x: p.x + 1, y: p.y)); open = true }
                }
                c.stroke(line, with: .color(look.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }.frame(height: look.u * 1.3).accessibilityHidden(true)
        }.lineLimit(1).frame(width: look.u * 8.4, alignment: .leading)
    }
}

// MARK: - The period

let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute()
let dayMonth = Date.FormatStyle.dateTime.day().month(.abbreviated)
/// "31 Dec, 14:00 to 16:20", with the second day only when it differs.
func spell(_ w: (from: Date, to: Date)) -> String {
    let same = Calendar.current.isDate(w.from, inSameDayAs: w.to)
    return "\(w.from.formatted(dayMonth)), \(w.from.formatted(clock)) to \(same ? "" : w.to.formatted(dayMonth) + ", ")\(w.to.formatted(clock))"
}
func axisLabel(_ d: Date, _ step: TimeInterval) -> String {
    step >= 86400 || Calendar.current.component(.hour, from: d) == 0 && Calendar.current.component(.minute, from: d) == 0 ? d.formatted(dayMonth) : d.formatted(clock)
}

/// Drag across a graph to choose a period.
struct Brush: ViewModifier {
    let model: Model, view: (from: Date, to: Date), left: CGFloat, right: CGFloat, tap: (CGPoint) -> Void
    @Environment(\.look) var look
    @State private var drag: (CGFloat, CGFloat)?
    @State private var origin = CGPoint.zero
    func body(content: Content) -> some View {
        GeometryReader { g in
            let width = max(1, g.size.width - left - right)
            let date = { (x: CGFloat) in view.from + Double(min(1, max(0, (x - left) / width))) * view.to.timeIntervalSince(view.from) }
            content.contentShape(Rectangle())
                .overlay(alignment: .topLeading) {
                    if let (a, b) = drag { Rectangle().fill(look.accent.opacity(0.18)).overlay(alignment: .leading) { Rectangle().fill(look.accent).frame(width: 1) }.overlay(alignment: .trailing) { Rectangle().fill(look.accent).frame(width: 1) }.frame(width: max(1, abs(b - a))).offset(x: min(a, b)).allowsHitTesting(false) }
                }
                .background(GeometryReader { p in Color.clear.onChange(of: p.frame(in: .named("root")).origin, initial: true) { origin = $1 } })
                .gesture(DragGesture(minimumDistance: 5).onChanged { v in
                    let a = min(max(v.startLocation.x, left), left + width), b = min(max(v.location.x, left), left + width)
                    drag = (a, b)
                    let p = Period.picked(date(a), date(b), in: view, now: model.now)
                    model.set(\.tip, Tip(text: (p.isLive ? "Last \(Rules.span(p.length)), live" : "\(spell(p.window(model.now)))\n\(Rules.span(p.length))"), at: CGPoint(x: origin.x + v.location.x, y: origin.y + v.location.y)))
                }.onEnded { _ in
                    if let (a, b) = drag { model.show(Period.picked(date(a), date(b), in: view, now: Date())) }
                    drag = nil; model.set(\.tip, nil)
                })
                .simultaneousGesture(SpatialTapGesture().onEnded { tap($0.location) })
        }
    }
}
extension View {
    func brush(_ model: Model, _ view: (from: Date, to: Date), left: CGFloat = 0, right: CGFloat = 0, tap: @escaping (CGPoint) -> Void = { _ in }) -> some View { modifier(Brush(model: model, view: view, left: left, right: right, tap: tap)) }
}

struct StripBar: View {
    @ObservedObject var model: Model
    var wide: Bool
    @Environment(\.look) var look
    static let lengths: [(String, TimeInterval)] = [("1 h", 3600), ("6 h", 21600), ("24 h", 86400), ("7 d", 604_800), ("30 d", 2_592_000)]
    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: look.u)) : AnyLayout(VStackLayout(alignment: .leading, spacing: look.u * 0.5))
        layout {
            HStack(spacing: 2) {
                Toggling(title: "Overview", on: Binding(get: { model.page == .overview }, set: { _ in model.page = .overview }))
                Toggling(title: "In words", on: $model.tells)
                Toggling(title: "Motion", on: Binding(get: { model.page == .motion }, set: { _ in model.page = .motion }))
                Rectangle().fill(look.axis).frame(width: 1, height: look.u * 1.2).padding(.horizontal, look.u * 0.5)
                ForEach(Self.lengths, id: \.0) { name, length in
                    Toggling(title: name, on: Binding(get: { model.period == .live(length) }, set: { _ in model.show(.live(length)) }))
                }
                Toggling(title: "Max", on: Binding(get: { model.isLongest }, set: { _ in model.show(.live(model.longest)) }))
            }.fixedSize()
            Strip(model: model).frame(height: look.u * 3.4)
            HStack(spacing: look.u * 0.4) {
                if model.period.isLive { Dot(color: look.good); Text(model.isLongest ? "Live, all \(Int((model.period.length / 86400).rounded(.up))) days" : "Live, last \(Rules.span(model.period.length))").foregroundStyle(look.ink2) }
                else { Text(spell(model.window)); Pill(title: "Go live") { model.show(.live(86400)) } }
                if !model.earlier.isEmpty { Pill(title: "Back") { model.back() } }
            }.font(look.font(0.9)).lineLimit(1).fixedSize()
        }
    }
}
struct Pill: View {
    @Environment(\.look) var look
    var title: String, strong = false, action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(look.font(0.88, .medium)).foregroundStyle(strong ? .white : look.ink).padding(.horizontal, look.u * 0.7).padding(.vertical, look.u * 0.22).background(strong ? look.accent : look.hover, in: RoundedRectangle(cornerRadius: look.u * 0.4)).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityIdentifier(title)
    }
}
struct Strip: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    var body: some View {
        let d = model.digest, view = d.strip.isEmpty ? model.stripWindow : (from: d.stripFrom, to: d.stripTo), w = model.window, reach = view.to.timeIntervalSince(view.from)
        Canvas { c, size in
            let base = size.height - look.u * 1.1, most = CGFloat(max(1, d.strip.max() ?? 1)), slot = size.width / CGFloat(max(1, d.strip.count))
            func x(_ t: Date) -> CGFloat { min(size.width, max(0, CGFloat(t.timeIntervalSince(view.from) / reach) * size.width)) }
            let chosen = CGRect(x: x(w.from), y: 0, width: max(2, x(w.to) - x(w.from)), height: base)
            c.fill(Path(roundedRect: chosen, cornerRadius: 3), with: .color(look.accent.opacity(0.16)))
            for (i, n) in d.strip.enumerated() where n > 0 {
                let mid = CGFloat(i) * slot + slot / 2, inside = mid >= chosen.minX && mid <= chosen.maxX, height = max(2, CGFloat(n) / most * (base - 4))
                c.fill(Path(CGRect(x: CGFloat(i) * slot, y: base - height, width: max(1, slot - 1), height: height)), with: .color(inside ? look.accent : look.axis))
            }
            c.fill(Path(CGRect(x: 0, y: base, width: size.width, height: 1)), with: .color(look.axis))
            for edge in [chosen.minX, chosen.maxX - 2] { c.fill(Path(roundedRect: CGRect(x: edge, y: 0, width: 2, height: base), cornerRadius: 1), with: .color(look.accent)) }
            let step = Scale.step(reach, most: 10)
            var t = Scale.start(view.from, step)
            while t < view.to {
                if x(t) > look.u, x(t) < size.width - look.u { c.draw(Text(axisLabel(t, step)).font(look.font(0.78)).foregroundStyle(look.ink2), at: CGPoint(x: x(t), y: base + look.u * 0.6)) }
                t += step
            }
        }
        .modifier(Brush(model: model, view: view, left: 0, right: 0, tap: { _ in }))
        .accessibilityLabel("History of active agents. Drag to choose a period; the buttons beside it choose common ones.")
    }
}
