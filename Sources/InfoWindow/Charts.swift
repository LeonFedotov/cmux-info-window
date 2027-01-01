// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

struct Legend: View {
    @Environment(\.look) var look
    var body: some View { HStack(spacing: look.u * 0.8) { ForEach(Family.allCases, id: \.self) { f in HStack(spacing: look.u * 0.35) { Dot(color: look.color(f), square: true); Text(f.title) } } }.font(look.font(0.85)).foregroundStyle(look.ink2).fixedSize() }
}

/// Both graphs and the detailed timeline start at the same place, so a moment is above itself in each.
@MainActor func axisLeft(_ width: CGFloat, _ u: CGFloat) -> CGFloat { min(width * 0.3, 15 * u) }

struct TimelineCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    @State private var table = false
    struct Mark { var rect: CGRect, bar: Bar }
    struct Plan { var rows: [String], marks: [Mark], left: CGFloat, step: CGFloat, window: (from: Date, to: Date) }
    func layout(_ size: CGSize) -> Plan {
        let u = look.u, w = model.window, height = size.height - 1.5 * u, digest = model.digest
        func last(_ s: String) -> Date { digest.bars[s]?.last?.to ?? .distantPast }
        let order = digest.bars.keys.sorted { (last($0), $0) > (last($1), $1) }
        let rows = Array(order.prefix(max(1, Int(height / (1.5 * u)))))
        let left = axisLeft(size.width, u), step = min(2.4 * u, height / CGFloat(max(1, rows.count))), thick = min(24, step * 0.55), width = size.width - left - 4
        func x(_ d: Date) -> CGFloat { left + CGFloat(min(1, max(0, d.timeIntervalSince(w.from) / w.to.timeIntervalSince(w.from)))) * width }
        var marks: [Mark] = []
        for (i, id) in rows.enumerated() { for b in digest.bars[id] ?? [] {
            let a = x(b.from), z = x(b.to)
            marks.append(Mark(rect: CGRect(x: a, y: CGFloat(i) * step + (step - thick) / 2, width: max(3, z - a - 1), height: thick), bar: b))
        } }
        return Plan(rows: rows, marks: marks, left: left, step: step, window: w)
    }
    var lines: [[String]] {
        model.digest.bars.values.flatMap { $0 }.sorted { $0.from > $1.from }.prefix(200).map { b in
            ["\(b.from.formatted(dayMonth)), \(b.from.formatted(clock))", model.title(b.chat) ?? "Untitled chat", b.family.title, Rules.span(b.to.timeIntervalSince(b.from))]
        }
    }
    var body: some View {
        Card {
            HStack { Heading(text: "Who worked when"); if let name = model.scopeName { Text(name).font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1) }; Spacer(minLength: 4); Legend(); Toggling(title: "Table", on: $table) }
            if model.digest.bars.isEmpty { Text(model.history.isEmpty ? "Reading your history" : "No agent worked in this period.").foregroundStyle(look.ink2) }
            else if table { ScrollView { VStack(spacing: look.u * 0.3) { TableRow(cells: ["Started", "Agent", "Model", "Took"], head: true); ForEach(Array(lines.enumerated()), id: \.offset) { _, cells in TableRow(cells: cells) } } } }
            else { GeometryReader { g in chart(layout(g.size)) } }
        }
    }
    func chart(_ l: Plan) -> some View {
        Canvas { c, size in draw(&c, size, l) }
            .hint(model) { p in note(p, l) }
            .brush(model, l.window, left: l.left, right: 4) { p in
                let row = Int(p.y / l.step)
                if l.rows.indices.contains(row) { model.select(session: l.rows[row]) }
            }
            .accessibilityLabel("Timeline of when each agent worked, coloured by model. The Table button lists it.")
    }
    func note(_ p: CGPoint, _ l: Plan) -> String? {
        let near = l.marks.filter { $0.rect.insetBy(dx: -4, dy: -6).contains(p) }
        guard let b = near.min(by: { abs($0.rect.midX - p.x) < abs($1.rect.midX - p.x) })?.bar else { return nil }
        let tokens = b.tokens > 0 ? ", \(b.tokens.formatted()) tokens written" : ""
        return "\(model.title(b.chat) ?? "Untitled chat")\n\(spell((b.from, b.to))), \(Rules.span(b.to.timeIntervalSince(b.from)))\n\(b.family.title)\(tokens)"
    }
    func draw(_ c: inout GraphicsContext, _ size: CGSize, _ l: Plan) {
        let u = look.u, bottom = CGFloat(l.rows.count) * l.step, width = size.width - l.left - 4, length = l.window.to.timeIntervalSince(l.window.from), step = Scale.step(length, most: 9)
        var t = Scale.start(l.window.from, step)
        while t < l.window.to {
            let x = l.left + CGFloat(t.timeIntervalSince(l.window.from) / length) * width
            c.fill(Path(CGRect(x: x, y: 0, width: 1, height: bottom)), with: .color(look.grid))
            if x < size.width - u { c.draw(Text(axisLabel(t, step)).font(look.font(0.8)).foregroundStyle(look.ink2), at: CGPoint(x: x, y: bottom + 0.8 * u)) }
            t += step
        }
        for (i, id) in l.rows.enumerated() {
            let name = Text(model.title(id) ?? "Untitled chat").font(look.font(0.85)).foregroundStyle(look.ink)
            c.draw(name, in: CGRect(x: 0, y: CGFloat(i) * l.step + l.step / 2 - 0.55 * u, width: l.left - u, height: 1.1 * u))
        }
        for m in l.marks { c.fill(Path(roundedRect: m.rect, cornerRadius: min(4, m.rect.width / 2)), with: .color(look.color(m.bar.family))) }
    }
}

struct ColumnsCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    @State private var table = false
    var body: some View {
        let d = model.digest, top = Double(d.columns.map(\.total).max() ?? 0)
        Card {
            HStack { Heading(text: "Tokens written per \(Scale.name(d.step))"); if let name = model.scopeName { Text(name).font(look.font(0.85)).foregroundStyle(look.ink2).lineLimit(1) }; Spacer(); Toggling(title: "Table", on: $table) }
            if top == 0 { Text(model.history.isEmpty ? "Reading your history" : "No tokens were written in this period.").foregroundStyle(look.ink2) }
            else if table {
                ScrollView { VStack(spacing: look.u * 0.3) { TableRow(cells: ["From"] + Family.allCases.map(\.title), head: true); ForEach(d.columns.reversed().filter { $0.total > 0 }, id: \.start) { h in TableRow(cells: ["\(h.start.formatted(dayMonth)), \(h.start.formatted(clock))"] + Family.allCases.map { (h.tokens[$0] ?? 0).formatted() }) } } }
            } else {
                GeometryReader { g in
                    let w = model.window, left = axisLeft(g.size.width, look.u)
                    Canvas { c, size in draw(&c, size, d, top, w, left) }
                        .hint(model) { p in note(p, g.size, d, w, left) }
                        .brush(model, w, left: left, right: 4)
                        .accessibilityLabel("Tokens written over the period, stacked by model. The Table button lists them.")
                }
            }
        }
    }
    func note(_ p: CGPoint, _ size: CGSize, _ d: Digest, _ w: (from: Date, to: Date), _ left: CGFloat) -> String? {
        guard p.x >= left else { return nil }
        let at = w.from + Double((p.x - left) / (size.width - left - 4)) * w.to.timeIntervalSince(w.from)
        guard let h = d.columns.last(where: { $0.start <= at }) else { return nil }
        var lines = [spell((h.start, h.start + d.step))]
        for f in Family.allCases { if let n = h.tokens[f], n > 0 { lines.append("\(f.title): \(n.formatted()) tokens") } }
        return (lines.count == 1 ? lines + ["Nothing written"] : lines).joined(separator: "\n")
    }
    func label(_ v: Double, _ most: Double) -> String { v == 0 ? "0" : most >= 1_000_000 ? "\((v / 1_000_000).formatted())M" : most >= 10_000 ? "\((v / 1000).formatted())K" : v.formatted() }
    /// The same time axis as the timeline above: a column covers exactly the time it counts.
    func draw(_ c: inout GraphicsContext, _ size: CGSize, _ d: Digest, _ top: Double, _ w: (from: Date, to: Date), _ left: CGFloat) {
        let u = look.u, length = w.to.timeIntervalSince(w.from), width = size.width - left - 4, slot = width * CGFloat(d.step / length), wide = max(1, min(24, slot * 0.7)), base = size.height - 1.4 * u
        let tick = Rules.tick(top), most = ceil(top / tick) * tick
        func x(_ t: Date) -> CGFloat { left + CGFloat(t.timeIntervalSince(w.from) / length) * width }
        func y(_ v: Double) -> CGFloat { base - CGFloat(v / most) * (base - 0.6 * u) }
        func small(_ t: Text) -> Text { t.font(look.font(0.8)).foregroundStyle(look.ink2) }
        for v in stride(from: 0, through: most, by: tick) {
            c.fill(Path(CGRect(x: left, y: y(v), width: size.width - left, height: 1)), with: .color(v == 0 ? look.axis : look.grid))
            c.draw(small(Text(label(v, most))), at: CGPoint(x: left - 0.5 * u, y: y(v)), anchor: .trailing)
        }
        for h in d.columns {
            // A column that begins before the period keeps the part inside it.
            let a = max(left, x(h.start)), b = min(left + width, x(h.start + d.step)), bar = min(wide, max(1, (b - a) * 0.7)), at = (a + b) / 2 - bar / 2, parts = Family.allCases.filter { (h.tokens[$0] ?? 0) > 0 }
            guard b > a else { continue }
            var sum = 0.0
            for (n, f) in parts.enumerated() {
                let low = y(sum); sum += Double(h.tokens[f] ?? 0); let high = y(sum)
                let rect = CGRect(x: at, y: high, width: bar, height: max(1, low - high - (n > 0 ? 2 : 0))), r: CGFloat = n == parts.count - 1 ? min(4, rect.height, bar / 2) : 0
                c.fill(UnevenRoundedRectangle(topLeadingRadius: r, topTrailingRadius: r).path(in: rect), with: .color(look.color(f)))
            }
        }
        let step = Scale.step(length, most: 9)
        var t = Scale.start(w.from, step)
        while t < w.to { if x(t) < size.width - u { c.draw(small(Text(axisLabel(t, step))), at: CGPoint(x: x(t), y: base + 0.8 * u)) }; t += step }
    }
}

extension InfoCore.Mark.Kind {
    var icon: String { switch self { case .publish: "shippingbox.fill"; case .merge: "arrow.triangle.merge"; case .pull: "arrow.triangle.pull"; case .commit: "smallcircle.filled.circle"; case .start: "play.fill"; case .close: "stop.fill"; case .push: "arrow.up"; case .tool: "wrench.adjustable" } }
    var title: String { switch self { case .publish: "Publish"; case .merge: "Merge"; case .pull: "Pull request"; case .commit: "Commit"; case .start: "Start"; case .close: "Closed"; case .push: "Push"; case .tool: "Tool" } }
}
/// The last ten hours in detail: what was started, committed, opened, merged and published, and the tools between.
struct ZoomCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    @State private var table = false
    struct Spot { var at: CGPoint, chat: String, marks: [InfoCore.Mark]; var first: InfoCore.Mark { marks.min { $0.kind.rawValue < $1.kind.rawValue }! } }
    struct Plan { var rows: [String], bars: [(CGRect, Family)], spots: [Spot], left: CGFloat, step: CGFloat, window: (from: Date, to: Date) }
    func tone(_ k: InfoCore.Mark.Kind) -> Color { switch k { case .publish: look.critical; case .merge: look.dark ? hex(0x9887ef) : hex(0x6a4ce2); case .pull, .start: look.good; case .commit, .push: look.accent; case .close, .tool: look.ink2 } }
    func plan(_ size: CGSize) -> Plan {
        let u = look.u, z = model.zoom, length = z.to.timeIntervalSince(z.from), height = size.height - 1.5 * u, left = axisLeft(size.width, u), width = size.width - left - 4
        let bars = model.digest.bars.mapValues { $0.filter { $0.to > z.from && $0.from < z.to } }.filter { !$0.value.isEmpty }, marks = Dictionary(grouping: model.zoomMarks, by: \.chat)
        func last(_ s: String) -> Date { max(bars[s]?.last?.to ?? .distantPast, marks[s]?.map(\.at).max() ?? .distantPast) }
        let all = Set(bars.keys).union(marks.keys).sorted { (last($0), $0) > (last($1), $1) }, rows = Array(all.prefix(max(1, Int(height / (2.3 * u))))), step = min(3.4 * u, height / CGFloat(max(1, rows.count)))
        func x(_ d: Date) -> CGFloat { left + CGFloat(min(1, max(0, d.timeIntervalSince(z.from) / length))) * width }
        var rects: [(CGRect, Family)] = [], spots: [Spot] = []
        for (i, id) in rows.enumerated() {
            let y = CGFloat(i) * step + step * 0.66
            for b in bars[id] ?? [] { rects.append((CGRect(x: x(b.from), y: y - 3, width: max(3, x(b.to) - x(b.from) - 1), height: 6), b.family)) }
            var row: [Spot] = []
            for m in (marks[id] ?? []).sorted(by: { $0.at < $1.at }) { // marks that would overlap share one place
                let at = x(m.at)
                if let n = row.indices.last, at - row[n].at.x < u * 1.35 { row[n].marks.append(m) } else { row.append(Spot(at: CGPoint(x: at, y: y), chat: id, marks: [m])) }
            }
            spots += row
        }
        return Plan(rows: rows, bars: rects, spots: spots, left: left, step: step, window: z)
    }
    var body: some View {
        let z = model.zoom
        Card {
            HStack(spacing: look.u * 0.8) {
                Heading(text: "Last \(Rules.span(z.to.timeIntervalSince(z.from))) in detail"); Spacer(minLength: 4)
                HStack(spacing: look.u * 0.7) { ForEach([InfoCore.Mark.Kind.start, .commit, .pull, .merge, .publish, .close, .tool], id: \.self) { k in HStack(spacing: 3) { Image(systemName: k.icon).foregroundStyle(tone(k)); Text(k.title) } } }.font(look.font(0.78)).foregroundStyle(look.ink2).lineLimit(1).fixedSize()
                Toggling(title: "Table", on: $table)
            }
            if model.digest.minutes.isEmpty { Text(model.history.isEmpty ? "Reading your history" : "Nothing happened in these hours.").foregroundStyle(look.ink2) }
            else if table {
                ScrollView { VStack(spacing: look.u * 0.3) { TableRow(cells: ["When", "Agent", "What", "Detail"], head: true); ForEach(Array(model.zoomMarks.sorted { $0.at > $1.at }.prefix(300).enumerated()), id: \.offset) { _, m in TableRow(cells: [m.at.formatted(clock), model.title(m.chat) ?? "Untitled chat", m.kind.title, m.text]) } } }
            } else { GeometryReader { g in chart(plan(g.size)) } }
        }
    }
    func chart(_ l: Plan) -> some View {
        Canvas { c, size in draw(&c, size, l) }
            .hint(model) { p in note(p, l) }
            .brush(model, l.window, left: l.left, right: 4) { p in let row = Int(p.y / l.step); if l.rows.indices.contains(row) { model.select(session: l.rows[row]) } }
            .accessibilityLabel("The last hours in detail, with commits, pull requests, publishes and tools marked. The Table button lists them.")
    }
    func note(_ p: CGPoint, _ l: Plan) -> String? {
        guard let s = l.spots.filter({ hypot($0.at.x - p.x, $0.at.y - p.y) < look.u * 1.1 }).min(by: { abs($0.at.x - p.x) < abs($1.at.x - p.x) }) else { return nil }
        let tools = Dictionary(grouping: s.marks.filter { $0.kind == .tool }, by: \.text).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map { $0.value.count > 1 ? "\($0.key), \($0.value.count) times" : $0.key }
        let big = s.marks.filter { $0.kind != .tool }.sorted { $0.kind.rawValue < $1.kind.rawValue }.prefix(4).map { "\($0.kind.title), \($0.at.formatted(clock)): \($0.text)" }
        return ([model.title(s.chat) ?? "Untitled chat"] + big + (tools.isEmpty ? [] : ["Tools: " + tools.prefix(6).joined(separator: ", ")])).joined(separator: "\n")
    }
    func draw(_ c: inout GraphicsContext, _ size: CGSize, _ l: Plan) {
        let u = look.u, bottom = CGFloat(l.rows.count) * l.step, width = size.width - l.left - 4, length = l.window.to.timeIntervalSince(l.window.from), step = Scale.step(length, most: 11)
        var t = Scale.start(l.window.from, step)
        while t < l.window.to {
            let x = l.left + CGFloat(t.timeIntervalSince(l.window.from) / length) * width
            c.fill(Path(CGRect(x: x, y: 0, width: 1, height: bottom)), with: .color(look.grid))
            if x < size.width - u { c.draw(Text(axisLabel(t, step)).font(look.font(0.8)).foregroundStyle(look.ink2), at: CGPoint(x: x, y: bottom + 0.8 * u)) }
            t += step
        }
        for (i, id) in l.rows.enumerated() { c.draw(Text(model.title(id) ?? "Untitled chat").font(look.font(0.85)).foregroundStyle(look.ink), in: CGRect(x: 0, y: CGFloat(i) * l.step + l.step * 0.66 - 0.55 * u, width: l.left - u, height: 1.1 * u)) }
        for (rect, family) in l.bars { c.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(look.color(family).opacity(0.75))) }
        var free: [CGFloat: CGFloat] = [:] // where the last name in each row ends
        for s in l.spots {
            let m = s.first, big = m.kind != .tool, r = big ? u * 0.62 : u * 0.34, box = CGRect(x: s.at.x - r, y: s.at.y - r, width: r * 2, height: r * 2)
            c.fill(Path(ellipseIn: box.insetBy(dx: -2, dy: -2)), with: .color(look.surface))
            if big {
                c.fill(Path(ellipseIn: box), with: .color(tone(m.kind)))
                var icon = c.resolve(Image(systemName: m.kind.icon)); icon.shading = .color(.white); c.draw(icon, in: box.insetBy(dx: r * 0.5, dy: r * 0.5))
            } else { var d = Path(); d.move(to: CGPoint(x: box.midX, y: box.minY)); d.addLine(to: CGPoint(x: box.maxX, y: box.midY)); d.addLine(to: CGPoint(x: box.midX, y: box.maxY)); d.addLine(to: CGPoint(x: box.minX, y: box.midY)); d.closeSubpath(); c.fill(d, with: .color(tone(.tool))) }
            let same = s.marks.filter { $0.kind == m.kind }, word = big ? m.kind.title : Dictionary(grouping: same, by: \.text).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
            let name = c.resolve(Text(same.count > 1 && big ? "\(word) \(same.count)" : word).font(look.font(0.72)).foregroundStyle(big ? look.ink : look.ink2)), w = name.measure(in: CGSize(width: 200, height: 40)).width
            let x = min(size.width - w / 2, max(l.left + w / 2, s.at.x))
            if x - w / 2 > (free[s.at.y] ?? 0) + 5 { c.draw(name, at: CGPoint(x: x, y: s.at.y - r - u * 0.62)); free[s.at.y] = x + w / 2 }
        }
    }
}
