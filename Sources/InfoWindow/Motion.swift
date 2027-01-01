// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

/// What is in the air right now. Each thing that moves began as one real event in a session.
@MainActor final class SceneModel {
    struct Flying { var beat: Beat, born: Double, life: Double, seed: Double }
    struct Body { var at: CGPoint, goal: CGPoint, radius: CGFloat }
    struct Island: Identifiable, Equatable { var id: String, name: String, center: CGPoint, radius: CGFloat }

    private(set) var flying: [Flying] = [], running: [String: Flying] = [:], bodies: [String: Body] = [:], islands: [Island] = []
    private(set) var when: Date?, isReplay = false
    private var seen: [String: Bool] = [:], tape: [Beat] = [], tapeAt: [Double] = [], tapeLength = 1.0, head = 0, tapeStart: Double?, lastLive = -1e9, arranged = ""
    private var clock: Double { Date().timeIntervalSinceReferenceDate }
    var isBusy: Bool { !flying.isEmpty || !running.isEmpty }

    // MARK: Events

    /// Beats of a session that is running now. One seen before only counts again when its command ends.
    func live(_ beats: [Beat], first: Bool) {
        for b in beats {
            let key = b.chat + b.call, ended = b.end != nil
            if let was = seen[key] { if !was, ended { seen[key] = true; finish(key, failed: b.failed) }; continue }
            seen[key] = ended
            // What a session said before this view opened is not news; a command still running is.
            if first, ended { continue }
            lastLive = clock
            begin(b, at: clock, key: key)
        }
        if seen.count > 20_000 { seen.removeAll() }
    }
    private func begin(_ b: Beat, at t: Double, key: String) {
        let flight = Flying(beat: b, born: t, life: b.kind == .message ? 6 : b.kind == .thought ? 2.6 : b.kind == .prompt ? 2.2 : 1.8, seed: Double(abs(key.hashValue % 1000)) / 1000)
        if b.kind == .command, b.end == nil { running[key] = flight } else { flying.append(flight) }
        if flying.count > 160 { flying.removeFirst(flying.count - 160) }
    }
    private func finish(_ key: String, failed: Bool) {
        guard var f = running.removeValue(forKey: key) else { return }
        f.beat.end = Date(); f.beat.failed = failed; f.born = clock; f.life = 1.6
        flying.append(f)
    }

    /// Past beats, played in a loop of about two minutes. Long pauses are cut short.
    func replay(_ beats: [Beat]) {
        let most = 1500, step = max(1, beats.count / most)
        let list = beats.enumerated().filter { $0.element.kind == .prompt || $0.offset % step == 0 }.map(\.element)
        guard list.last?.at != tape.last?.at || list.count != tape.count else { return }
        var at = 0.0, times: [Double] = []
        for (i, b) in list.enumerated() { if i > 0 { at += min(20, max(0.05, b.at.timeIntervalSince(list[i - 1].at))) }; times.append(at) }
        let speed = max(1, at / 120)
        tape = list; tapeAt = times.map { $0 / speed }; tapeLength = at / speed + 5; tapeStart = nil; head = 0
    }

    /// Moves time on. `live` is false for a period in the past, which is always a replay.
    func advance(_ t: Double, live: Bool) {
        flying.removeAll { t - $0.born > $0.life }
        running = live ? running.filter { t - $0.value.born < 3600 } : [:]
        for (id, b) in bodies { bodies[id]!.at.x += (b.goal.x - b.at.x) * 0.06; bodies[id]!.at.y += (b.goal.y - b.at.y) * 0.06 }
        // With nothing new for a while, the recent past plays, and says so.
        isReplay = !live || (running.isEmpty && t - lastLive > 25)
        guard isReplay, !tape.isEmpty else { tapeStart = nil; when = nil; return }
        if tapeStart == nil || t - tapeStart! > tapeLength { tapeStart = t; head = 0 }
        let now = t - tapeStart!
        while head < tape.count, tapeAt[head] <= now {
            if now - tapeAt[head] < 1 { begin(Beat(chat: tape[head].chat, kind: tape[head].kind, text: tape[head].text, at: tape[head].at, end: tape[head].end ?? tape[head].at, failed: tape[head].failed, call: tape[head].call), at: t, key: "tape\(head)") }
            when = tape[head].at; head += 1
        }
    }

    // MARK: Where things are

    /// Islands for workspaces, bodies for agents. They keep their places until something joins or leaves.
    func arrange(_ groups: [(id: String, name: String, agents: [(id: String, size: Double)])], in size: CGSize) {
        let key = groups.map { "\($0.id):\($0.agents.map(\.id).joined(separator: ","))" }.joined(separator: "|") + "\(Int(size.width / 20))x\(Int(size.height / 20))"
        guard key != arranged, size.width > 50, !groups.isEmpty else { return }
        arranged = key
        let raw = groups.map { 0.75 + sqrt(Double($0.agents.count)) * 0.62 }, aspect = Double(size.width / size.height)
        // Start on a spiral, then push apart what overlaps and pull everything to the middle.
        var spots = groups.indices.map { i in let a = Double(i) * 2.4, d = sqrt(Double(i)) * 2.1; return (x: cos(a) * d * aspect, y: sin(a) * d) }
        for _ in 0..<240 {
            for i in spots.indices {
                spots[i].x *= 1 - 0.018 / aspect; spots[i].y *= 1 - 0.018 * aspect
                for j in spots.indices where j > i {
                    let dx = spots[j].x - spots[i].x, dy = spots[j].y - spots[i].y, d = max(0.01, sqrt(dx * dx + dy * dy)), push = raw[i] + raw[j] + 0.3 + 0.45 * abs(dy) / d - d // more room above and below, for the names
                    if push > 0 { let x = dx / d * push / 2, y = dy / d * push / 2; spots[i].x -= x; spots[i].y -= y; spots[j].x += x; spots[j].y += y }
                }
            }
        }
        let left = spots.indices.map { spots[$0].x - raw[$0] }.min()!, right = spots.indices.map { spots[$0].x + raw[$0] }.max()!, top = spots.indices.map { spots[$0].y - raw[$0] }.min()!, bottom = spots.indices.map { spots[$0].y + raw[$0] }.max()!
        let scale = min(Double(size.width) * 0.94 / (right - left), Double(size.height) * 0.76 / (bottom - top), Double(size.height) * 0.22)
        let ox = Double(size.width) / 2 - (left + right) / 2 * scale, oy = Double(size.height) * 0.45 - (top + bottom) / 2 * scale
        islands = groups.indices.map { i in Island(id: groups[i].id, name: groups[i].name, center: CGPoint(x: spots[i].x * scale + ox, y: spots[i].y * scale + oy), radius: raw[i] * scale) }
        var next: [String: Body] = [:]
        for (i, g) in groups.enumerated() {
            let island = islands[i], n = g.agents.count
            for (k, a) in g.agents.enumerated() {
                let angle = Double(k) * 2.4 + 0.6, far = n == 1 ? 0 : island.radius * 0.74 * sqrt((Double(k) + 0.5) / Double(n))
                let goal = CGPoint(x: island.center.x + cos(angle) * far, y: island.center.y + sin(angle) * far), room = island.radius / (sqrt(Double(n)) * 2.6)
                next[a.id] = Body(at: bodies[a.id]?.at ?? goal, goal: goal, radius: max(7, min(room, 12 + 22 * sqrt(a.size))))
            }
        }
        bodies = next
    }
}

struct MotionView: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    @Environment(\.accessibilityReduceMotion) var still
    var groups: [(id: String, name: String, agents: [(id: String, size: Double)])] {
        let list = model.agents.filter(model.active), by = Dictionary(grouping: list) { model.homes[$0.id] ?? "" }
        var all = (model.places + [.none]).compactMap { p -> (id: String, name: String, agents: [(id: String, size: Double)])? in
            guard let agents = by[p.id] else { return nil }
            return (p.id, p.name, agents.sorted { $0.id < $1.id }.prefix(14).map { a in (a.agent, a.context.flatMap { c in a.window.map { Double(c) / Double(max(1, $0)) } } ?? 0.2) })
        }
        let others = model.elsewhere.prefix(10)
        if !others.isEmpty { all.append(("elsewhere", "Not open in cmux", others.map { ($0.session, 0.15) })) }
        return Array(all.sorted { $0.agents.count > $1.agents.count }.prefix(14))
    }
    var body: some View {
        let groups = groups
        GeometryReader { g in
            // Calm when nothing flies: fewer pictures a second.
            TimelineView(.animation(minimumInterval: still ? 1 : model.scene.isBusy ? 1.0 / 24 : 1.0 / 12)) { frame in
                let _ = model.scene.arrange(groups, in: g.size)
                let _ = model.scene.advance(frame.date.timeIntervalSinceReferenceDate, live: model.period.isLive)
                Canvas { c, size in Painter(model: model, look: look, size: size, t: frame.date.timeIntervalSinceReferenceDate).draw(&c) }
                    .background { Ground(islands: model.scene.islands, look: look).equatable() }
                    .overlay(alignment: .topLeading) { status.padding(look.u) }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in if let id = hit(p) { model.select(session: id) } else { model.select(nil) } }
            .hint(model) { p in hit(p).map { id in
                let a = model.agent(session: id)
                return [model.title(id) ?? "Untitled chat", a.map { Rules.model($0.model) }, a.flatMap { $0.state == .working ? $0.step : nil }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            } }
        }
        .overlay(alignment: .bottom) { MotionLegend().padding(.bottom, look.u * 0.7) }
        .background(RadialGradient(colors: look.dark ? [hex(0x172036), hex(0x0a0d16)] : [hex(0xffffff), hex(0xe9eef8)], center: .center, startRadius: 0, endRadius: look.u * 60), in: RoundedRectangle(cornerRadius: look.u * 0.8))
        .clipShape(RoundedRectangle(cornerRadius: look.u * 0.8)).overlay(RoundedRectangle(cornerRadius: look.u * 0.8).strokeBorder(look.edge))
        .accessibilityElement().accessibilityLabel("A moving picture of what agents do. The Overview shows the same as text.")
    }
    func hit(_ p: CGPoint) -> String? {
        model.scene.bodies.filter { hypot($0.value.at.x - p.x, $0.value.at.y - p.y) < $0.value.radius + 10 }.min { hypot($0.value.at.x - p.x, $0.value.at.y - p.y) < hypot($1.value.at.x - p.x, $1.value.at.y - p.y) }?.key
    }
    @ViewBuilder var status: some View {
        HStack(spacing: look.u * 0.5) {
            Dot(color: model.scene.isReplay ? look.axis : look.good)
            if let at = model.scene.when { Text("Replay, \(at.formatted(dayMonth)), \(at.formatted(clock))").monospacedDigit() } else { Text(model.scene.isReplay ? "Nothing to replay in this period yet" : "Live") }
        }.font(look.font(0.95, .medium)).padding(.horizontal, look.u * 0.7).padding(.vertical, look.u * 0.35).background(look.surface.opacity(0.75), in: Capsule())
    }
}
/// The islands and stars, painted once: only what lives on them moves.
struct Ground: View, Equatable {
    let islands: [SceneModel.Island], look: Look
    static func == (a: Ground, b: Ground) -> Bool { a.islands == b.islands && a.look.dark == b.look.dark && a.look.u == b.look.u }
    var body: some View {
        Canvas { c, size in
            func ring(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
            for i in 0..<70 {
                let x = (sin(Double(i) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1), y = (sin(Double(i) * 78.233) * 12543.123).truncatingRemainder(dividingBy: 1)
                c.fill(ring(CGPoint(x: abs(x) * size.width, y: abs(y) * size.height), i % 5 == 0 ? 1.3 : 0.8), with: .color(look.ink.opacity(0.08 + 0.02 * Double(i % 7))))
            }
            for island in islands {
                let r = island.radius
                c.fill(ring(island.center, r), with: .radialGradient(Gradient(colors: [look.accent.opacity(look.dark ? 0.16 : 0.11), look.accent.opacity(0.015)]), center: island.center, startRadius: 0, endRadius: r))
                c.stroke(ring(island.center, r), with: .color(look.accent.opacity(0.22)), lineWidth: 1)
                c.draw(Text(island.name).font(look.font(0.9, .medium)).foregroundStyle(look.ink2), at: CGPoint(x: island.center.x, y: island.center.y - r - look.u * 0.7))
            }
        }
    }
}
struct MotionLegend: View {
    @Environment(\.look) var look
    var body: some View {
        HStack(spacing: look.u * 1.3) {
            ForEach([("paperplane.fill", "Your prompt"), ("text.bubble", "Reply"), ("ellipsis", "Thinking"), ("circle.dotted", "Command running"), ("arrow.down.right.and.arrow.up.left", "Reading"), ("sparkles", "Editing"), ("globe", "Web"), ("diamond", "Other tool")], id: \.0) { icon, name in
                HStack(spacing: look.u * 0.35) { Image(systemName: icon); Text(name) }
            }
        }.font(look.font(0.8)).foregroundStyle(look.ink2).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, look.u)
    }
}

@MainActor struct Painter {
    let model: Model, look: Look, size: CGSize, t: Double
    var u: CGFloat { look.u }
    var scene: SceneModel { model.scene }
    func ease(_ x: Double) -> Double { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
    func ring(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
    /// Everything floats a little, each in its own time.
    func spot(_ id: String) -> (at: CGPoint, r: CGFloat)? {
        scene.bodies[id].map { b in let s = Double(abs(id.hashValue % 628)) / 100; return (CGPoint(x: b.at.x + sin(t * 0.5 + s) * 3, y: b.at.y + cos(t * 0.63 + s * 1.7) * 3.5), b.radius) }
    }
    var you: CGPoint { CGPoint(x: size.width / 2, y: size.height - u * 3.6) }

    func draw(_ c: inout GraphicsContext) {
        let scope = model.scope
        // Lines from an agent to what it started.
        for a in model.agents { if let up = a.startedBy.flatMap(model.agent(id:)), let p = spot(a.agent), let q = spot(up.agent) { var line = Path(); line.move(to: q.at); line.addLine(to: p.at); c.stroke(line, with: .color(look.ink2.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 4])) } }
        c.fill(ring(you, 5), with: .color(look.ink)); c.draw(Text("You").font(look.font(0.85, .medium)).foregroundStyle(look.ink2), at: CGPoint(x: you.x, y: you.y + u * 0.95))

        var taken: [CGRect] = scene.islands.map { CGRect(x: $0.center.x - u * 5, y: $0.center.y - $0.radius - u * 1.4, width: u * 10, height: u * 1.4) }
        let hot = Set(scene.flying.map(\.beat.chat) + scene.running.values.map(\.beat.chat))
        // The busy ones are named first; a name that would cover another is left out, and hovering still shows it.
        let busy = hot.union(model.agents.filter { $0.state != .idle }.map(\.agent))
        for id in scene.bodies.keys.sorted(by: { (busy.contains($0) ? 0 : 1, $0) < (busy.contains($1) ? 0 : 1, $1) }) { body(&c, id, faded: scope.map { !$0.contains(id) } ?? false, hot: hot.contains(id), &taken) }
        var bubbles: [CGRect] = []
        for (key, f) in scene.running.sorted(by: { $0.key < $1.key }) { orbit(&c, f, key, &bubbles) }
        // Only an agent's two newest things say what they are; the rest just move.
        var said: [String: Int] = [:]
        for f in scene.flying.reversed() where scope?.contains(f.beat.chat) ?? true {
            var quiet = f
            if f.beat.kind != .thought, f.beat.kind != .prompt { said[f.beat.chat, default: 0] += 1; if said[f.beat.chat]! > 2 { quiet.beat.text = "" } }
            fly(&c, quiet, &bubbles)
        }
    }

    func body(_ c: inout GraphicsContext, _ id: String, faded: Bool, hot: Bool, _ taken: inout [CGRect]) {
        guard let (p, r) = spot(id) else { return }
        let a = model.agent(session: id), live = model.period.isLive && !scene.isReplay, working = live && a?.state == .working, asks = live && a?.state == .input
        var c = c
        c.opacity = faded ? 0.18 : working || asks || hot ? 1 : 0.5
        let color = a.map { look.color($0.family) } ?? look.axis
        if working || hot { c.fill(ring(p, r * 2.1), with: .radialGradient(Gradient(colors: [color.opacity(0.35 + 0.1 * sin(t * 2.4)), color.opacity(0)]), center: p, startRadius: r * 0.6, endRadius: r * 2.1)) }
        if asks { let k = (t * 0.7).truncatingRemainder(dividingBy: 1); c.stroke(ring(p, r + CGFloat(k) * r * 1.4), with: .color(look.warning.opacity(1 - k)), lineWidth: 2.5) }
        c.fill(ring(p, r), with: .color(color))
        c.fill(ring(CGPoint(x: p.x - r * 0.3, y: p.y - r * 0.35), r * 0.42), with: .color(.white.opacity(0.18)))
        if let used = a?.context, let window = a?.window, window > 0 { // how full its context is
            var arc = Path(); arc.addArc(center: p, radius: r + 4, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(1, Double(used) / Double(window))), clockwise: false)
            c.stroke(arc, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        for (i, s) in (live ? a?.subs.filter(\.running) ?? [] : []).enumerated() { // subagents circle the agent that started them
            let w = t * 0.9 + Double(i) * 2.1 + Double(abs(s.id.hashValue % 100)), far = r + u * 0.95
            c.fill(ring(CGPoint(x: p.x + CGFloat(cos(w)) * far, y: p.y + CGFloat(sin(w)) * far), max(3, r * 0.26)), with: .color(color.opacity(0.9)))
        }
        let title = model.title(id) ?? "Untitled chat", words = c.resolve(Text(title.count > 28 ? title.prefix(27) + "…" : title).font(look.font(0.78)).foregroundStyle(look.ink)), s = words.measure(in: CGSize(width: u * 24, height: u * 2))
        let goal = scene.bodies[id]!.goal, box = CGRect(x: goal.x - s.width / 2, y: goal.y + r + u * 0.85 - s.height / 2, width: s.width, height: s.height).insetBy(dx: -3, dy: -1) // where it rests, so names do not blink as it floats
        if !taken.contains(where: box.intersects) { taken.append(box); c.draw(words, at: CGPoint(x: p.x, y: p.y + r + u * 0.85)) }
    }
    /// A command circles its agent for as long as it runs.
    func orbit(_ c: inout GraphicsContext, _ f: SceneModel.Flying, _ key: String, _ bubbles: inout [CGRect]) {
        guard let (p, r) = spot(f.beat.chat) else { return }
        let far = r + u * 0.8, w = (t - f.born) * 3 + f.seed * 6.28
        c.stroke(ring(p, far), with: .color(look.good.opacity(0.22)), lineWidth: 1)
        for k in 0..<10 { let v = w - Double(k) * 0.11; c.fill(ring(CGPoint(x: p.x + CGFloat(cos(v)) * far, y: p.y + CGFloat(sin(v)) * far), 3.4 - CGFloat(k) * 0.28), with: .color(look.good.opacity(1 - Double(k) / 10))) }
        label(&c, f.beat.text, CGPoint(x: p.x, y: p.y - far - u * 0.9), 1, &bubbles)
    }
    /// A bubble of words. One that would cover another moves up out of its way.
    func label(_ c: inout GraphicsContext, _ text: String, _ at: CGPoint, _ alpha: Double, _ bubbles: inout [CGRect]) {
        guard !text.isEmpty, alpha > 0.02 else { return }
        let words = c.resolve(Text(text.count > 46 ? text.prefix(45) + "…" : text).font(look.font(0.8)).foregroundStyle(look.ink)), s = words.measure(in: CGSize(width: u * 24, height: u * 2))
        let x = min(size.width - s.width / 2 - 10, max(s.width / 2 + 10, at.x)), start = CGRect(x: x - s.width / 2 - 7, y: at.y - s.height / 2 - 4, width: s.width + 14, height: s.height + 8)
        var box = start, tries = 0
        while let other = bubbles.first(where: { $0.intersects(box) }), tries < 6 { box.origin.y = other.minY - box.height - 3; tries += 1 }
        bubbles.append(box)
        var c = c; c.opacity = alpha
        c.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(look.surface.opacity(0.88))); c.stroke(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(look.edge), lineWidth: 1)
        c.draw(words, at: CGPoint(x: x, y: box.midY))
    }
    func fly(_ c: inout GraphicsContext, _ f: SceneModel.Flying, _ bubbles: inout [CGRect]) {
        guard let (p, r) = spot(f.beat.chat) else { return }
        let k = (t - f.born) / f.life, fade = 1 - ease((k - 0.7) / 0.3), color = model.agent(session: f.beat.chat).map { look.color($0.family) } ?? look.accent, above = CGPoint(x: p.x, y: p.y - r - u * 1.5)
        func dots(_ n: Int, _ place: (Int) -> (CGPoint, CGFloat, Double), _ color: Color) { for i in 0..<n { let (q, s, o) = place(i); c.fill(ring(q, s), with: .color(color.opacity(o))) } }
        func along(_ a: CGPoint, _ b: CGPoint, _ k: Double, bend: CGFloat) -> CGPoint { let m = CGPoint(x: (a.x + b.x) / 2 + bend, y: min(a.y, b.y) - abs(bend)), q = CGFloat(k); return CGPoint(x: (1 - q) * (1 - q) * a.x + 2 * q * (1 - q) * m.x + q * q * b.x, y: (1 - q) * (1 - q) * a.y + 2 * q * (1 - q) * m.y + q * q * b.y) }
        switch f.beat.kind {
        case .prompt: // a comet from you
            let go = ease(k / 0.55)
            if go < 1 { dots(14, { i in let q = max(0, go - Double(i) * 0.022); return (along(you, p, q, bend: CGFloat(f.seed - 0.5) * 160), 5 - CGFloat(i) * 0.33, 1 - Double(i) / 14) }, look.ink) }
            else { c.stroke(ring(p, r + CGFloat(k - 0.55) * 90), with: .color(look.ink.opacity(fade * 0.8)), lineWidth: 2) }
        case .message: // words that rise
            c.stroke(ring(p, r + CGFloat(min(1, k * 4)) * u * 2), with: .color(color.opacity(max(0, 0.7 - k * 3))), lineWidth: 2)
            label(&c, f.beat.text, CGPoint(x: above.x, y: above.y - CGFloat(ease(k)) * u * 3.4), min(1, k * 8) * fade, &bubbles)
        case .thought: dots(3, { i in (CGPoint(x: above.x + CGFloat(i - 1) * 9, y: above.y + CGFloat(sin(t * 7 + Double(i))) * 3.5), 3, fade * 0.8) }, look.ink2)
        case .command: // it ended: well or badly
            let tone = f.beat.failed ? look.critical : look.good
            c.stroke(ring(p, r + CGFloat(ease(k)) * u * 1.8), with: .color(tone.opacity(fade)), lineWidth: 3 * CGFloat(1 - k) + 0.5)
            dots(10, { i in let w = Double(i) * 0.628 + f.seed * 6; return (CGPoint(x: p.x + CGFloat(cos(w) * ease(k)) * (r + u * 2), y: p.y + CGFloat(sin(w) * ease(k)) * (r + u * 2)), 2.4, fade) }, tone)
            label(&c, f.beat.text, above, min(1, k * 8) * fade, &bubbles)
        case .read, .search: // dots drawn in
            dots(9, { i in let w = Double(i) * 0.7 + f.seed * 6, q = 1 - ease(k * 1.3 - Double(i) * 0.03); return (CGPoint(x: p.x + CGFloat(cos(w) * q) * (r + u * 3.4), y: p.y + CGFloat(sin(w) * q) * (r + u * 3.4)), 2.3, min(1, k * 5) * fade) }, color)
            label(&c, f.beat.text, above, min(1, k * 8) * fade * 0.9, &bubbles)
        case .edit: // sparks thrown out
            dots(14, { i in let w = Double(i) * 0.449 + f.seed * 6, far = ease(k) * Double(r + u * (1.6 + CGFloat(i % 3))); return (CGPoint(x: p.x + CGFloat(cos(w) * far), y: p.y + CGFloat(sin(w) * far) + CGFloat(k * k) * 16), 2.6 * CGFloat(1 - k) + 0.6, fade) }, look.warning)
            label(&c, f.beat.text, above, min(1, k * 8) * fade, &bubbles)
        case .fetch: // an arc from outside
            let from = CGPoint(x: f.seed < 0.5 ? -10 : size.width + 10, y: size.height * CGFloat(0.15 + f.seed * 0.3))
            dots(12, { i in (along(from, p, max(0, ease(k * 1.25) - Double(i) * 0.02), bend: f.seed < 0.5 ? 60 : -60), 3.2 - CGFloat(i) * 0.2, (1 - Double(i) / 12) * fade) }, look.color(.fable))
            label(&c, f.beat.text, above, min(1, k * 8) * fade, &bubbles)
        case .agent, .other: // a tool of another kind
            let s = r + u * (0.5 + CGFloat(ease(k)) * 1.2); var d = Path(); d.move(to: CGPoint(x: p.x, y: p.y - s)); d.addLine(to: CGPoint(x: p.x + s, y: p.y)); d.addLine(to: CGPoint(x: p.x, y: p.y + s)); d.addLine(to: CGPoint(x: p.x - s, y: p.y)); d.closeSubpath()
            c.stroke(d, with: .color(color.opacity(fade)), lineWidth: 1.6)
            label(&c, f.beat.text, above, min(1, k * 8) * fade, &bubbles)
        }
    }
}
