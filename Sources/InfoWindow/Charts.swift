// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

struct Legend: View {
    @Environment(\.look) var look
    var body: some View { HStack(spacing: look.u * 0.8) { ForEach(Family.allCases, id: \.self) { f in HStack(spacing: look.u * 0.35) { Dot(color: look.color(f), square: true); Text(f.title) } } }.font(look.font(0.85)).foregroundStyle(look.ink2).fixedSize() }
}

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
        let left = min(size.width * 0.34, 18 * u), step = min(2.4 * u, height / CGFloat(max(1, rows.count))), thick = min(24, step * 0.55), width = size.width - left - 4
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
            HStack { Heading(text: "Who worked when"); Spacer(minLength: 4); Legend(); Toggling(title: "Table", on: $table) }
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
            HStack { Heading(text: "Tokens written per \(Scale.name(d.step))"); Spacer(); Toggling(title: "Table", on: $table) }
            if top == 0 { Text(model.history.isEmpty ? "Reading your history" : "No tokens were written in this period.").foregroundStyle(look.ink2) }
            else if table {
                ScrollView { VStack(spacing: look.u * 0.3) { TableRow(cells: ["From"] + Family.allCases.map(\.title), head: true); ForEach(d.columns.reversed().filter { $0.total > 0 }, id: \.start) { h in TableRow(cells: ["\(h.start.formatted(dayMonth)), \(h.start.formatted(clock))"] + Family.allCases.map { (h.tokens[$0] ?? 0).formatted() }) } } }
            } else {
                GeometryReader { g in
                    let end = (d.columns.last?.start ?? model.now) + d.step, view = (from: d.columns.first?.start ?? model.now, to: end)
                    Canvas { c, size in draw(&c, size, d, top) }
                        .hint(model) { p in note(p, g.size, d) }
                        .brush(model, view, left: left)
                        .accessibilityLabel("Tokens written over the period, stacked by model. The Table button lists them.")
                }
            }
        }
    }
    var left: CGFloat { 3.4 * look.u }
    func note(_ p: CGPoint, _ size: CGSize, _ d: Digest) -> String? {
        let i = Int((p.x - left) / ((size.width - left) / CGFloat(d.columns.count)))
        guard p.x >= left, d.columns.indices.contains(i) else { return nil }
        let h = d.columns[i]
        var lines = [spell((h.start, h.start + d.step))]
        for f in Family.allCases { if let n = h.tokens[f], n > 0 { lines.append("\(f.title): \(n.formatted()) tokens") } }
        return (lines.count == 1 ? lines + ["Nothing written"] : lines).joined(separator: "\n")
    }
    func label(_ v: Double, _ most: Double) -> String { v == 0 ? "0" : most >= 1_000_000 ? "\((v / 1_000_000).formatted())M" : most >= 10_000 ? "\((v / 1000).formatted())K" : v.formatted() }
    func draw(_ c: inout GraphicsContext, _ size: CGSize, _ d: Digest, _ top: Double) {
        let u = look.u, slot = (size.width - left) / CGFloat(d.columns.count), wide = min(24, slot * 0.7), base = size.height - 1.4 * u
        let tick = Rules.tick(top), most = ceil(top / tick) * tick, every = max(1, Int(ceil(4.2 * u / slot)))
        func y(_ v: Double) -> CGFloat { base - CGFloat(v / most) * (base - 0.6 * u) }
        func small(_ t: Text) -> Text { t.font(look.font(0.8)).foregroundStyle(look.ink2) }
        for v in stride(from: 0, through: most, by: tick) {
            c.fill(Path(CGRect(x: left, y: y(v), width: size.width - left, height: 1)), with: .color(v == 0 ? look.axis : look.grid))
            c.draw(small(Text(label(v, most))), at: CGPoint(x: left - 0.5 * u, y: y(v)), anchor: .trailing)
        }
        for (i, h) in d.columns.enumerated() {
            let x = left + CGFloat(i) * slot + (slot - wide) / 2, parts = Family.allCases.filter { (h.tokens[$0] ?? 0) > 0 }
            var sum = 0.0
            for (n, f) in parts.enumerated() {
                let low = y(sum); sum += Double(h.tokens[f] ?? 0); let high = y(sum)
                let rect = CGRect(x: x, y: high, width: wide, height: max(1, low - high - (n > 0 ? 2 : 0))), r: CGFloat = n == parts.count - 1 ? min(4, rect.height) : 0
                c.fill(UnevenRoundedRectangle(topLeadingRadius: r, topTrailingRadius: r).path(in: rect), with: .color(look.color(f)))
            }
            if i % every == every / 2 { c.draw(small(Text(axisLabel(h.start, d.step))), at: CGPoint(x: x + wide / 2, y: base + 0.8 * u)) }
        }
    }
}
