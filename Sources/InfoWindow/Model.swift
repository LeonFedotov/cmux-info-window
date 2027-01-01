// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import InfoCore
import SwiftUI

struct Tip: Equatable { var text: String; var at: CGPoint }
enum Choice: Equatable { case agent(String), sub(String, chat: String), past(String) }

/// Everything the pane shows. Work happens off the main thread; a value is set only when it changed,
/// so an idle pane draws nothing.
@MainActor final class Model: ObservableObject {
    typealias Source = @Sendable ([String]) async throws -> String

    @Published var agents: [Agent] = []
    @Published var limits: [Limit] = []
    @Published var git: [String: Git] = [:]
    @Published var history: [PastChat] = []
    @Published var digest = Digest()
    @Published var samples: [Sample] = []
    @Published var now = Date()
    @Published var problem: String?
    @Published var loaded = false
    @Published var tip: Tip?
    // The period, and the ones before it.
    @Published private(set) var period = Period.live(86400)
    @Published private(set) var earlier: [Period] = []
    // Agents and history.
    @Published var closed: Set<String> = []
    @Published var finished: Set<String> = []
    @Published var showsHistory = false
    @Published var search = ""
    @Published var harness: String?
    // The chosen session and what it said.
    @Published private(set) var choice: Choice?
    @Published var entries: [Entry] = []
    @Published var reading = false
    // Logs.
    @Published var streams: [LogStream] = []
    @Published var past: [LogStream] = []
    @Published var selected: Int?
    @Published var logText = ""
    @Published var follow = true
    @Published var who: String?
    @Published var logSearch = ""

    let logs: LogReader, index = ActivityIndex(), store: SampleStore, home: String
    var open: (URL) -> Void = { _ in }, copy: (String) -> Void = { _ in }, keepsSamples = false
    private var source: Source?, tasks: [Task<Void, Never>] = [], reader: Task<Void, Never>?, digesting: Task<Void, Never>?, remembering: Task<Void, Never>?
    private var pastText: [Int: String] = [:], others: [String: EventReader] = [:], ledger: [Turn] = [], tooMuch = false

    /// Another home and temp folder are for the demo: they keep your own records out of its pictures.
    init(home: String = NSHomeDirectory(), temp: String = "/private/tmp") {
        self.home = home
        logs = LogReader(root: temp, home: home)
        store = SampleStore(home + "/Library/Application Support/InfoWindow/samples.csv")
    }

    // MARK: What is shown

    var window: (from: Date, to: Date) { period.window(now) }
    var working: [Agent] { agents.filter { $0.state == .working } }
    var waiting: [Agent] { agents.filter { $0.state == .input } }
    func agent(session: String) -> Agent? { agents.first { $0.agent == session } }
    func agent(id: String) -> Agent? { agents.first { $0.id == id } }
    func title(_ session: String?) -> String? { session.flatMap { s in agent(session: s)?.title ?? history.first { $0.session == s }?.title } }
    func active(_ a: Agent) -> Bool {
        if digest.minutes[a.agent] != nil || digest.minutes[a.id] != nil { return true }
        guard period.isLive else { return false }
        return a.state != .idle || a.subs.contains(where: \.running) || (digest.bars.isEmpty && now.timeIntervalSince(a.updated) < 2 * 86400)
    }
    var tree: [TreeRow] { Tree.rows(agents, closed: closed, finished: finished, keep: active) }
    /// Chats that worked in this period but are not open in cmux: a terminal's, the Codex app's, closed ones.
    var elsewhere: [PastChat] { history.filter { digest.minutes[$0.session] != nil && !isOpen($0) } }
    var activeCount: Int { digest.minutes.count }
    func isOpen(_ c: PastChat) -> Bool { agent(session: c.session) != nil }
    var pastShown: [PastChat] {
        let words = search.lowercased().split(separator: " "), w = window
        return history.filter { c in
            (harness == nil || Rules.harness(c.harness) == harness) && (period.isLive || digest.minutes[c.session] != nil || (c.updated >= w.from && (c.created ?? c.updated) <= w.to))
                && words.allSatisfy { word in "\(name(c)) \(c.folder) \(c.preview)".lowercased().contains(word) }
        }
    }
    /// cmux's own title for a chat it knows; its record may only hold a short name.
    func name(_ c: PastChat) -> String { agent(session: c.session)?.title ?? c.title }
    var allLogs: [LogStream] {
        let known = Set(streams.compactMap(\.call)), w = window
        let all = (streams + past.filter { $0.call.map { !known.contains($0) } ?? true }).filter { $0.last >= w.from && $0.started <= w.to }
        return all.sorted { ($0.state == .running ? 0 : 1, $1.last, $1.id) < ($1.state == .running ? 0 : 1, $0.last, $0.id) }
    }
    var shown: [LogStream] {
        let words = logSearch.lowercased().split(separator: " ")
        return Array(allLogs.lazy.filter { s in (self.who == nil || s.agent == self.who) && words.allSatisfy { "\(s.name) \(s.command)".lowercased().contains($0) } }.prefix(300))
    }
    var running: [LogStream] { streams.filter { $0.state == .running } }
    var current: LogStream? { streams.first { $0.id == selected } ?? past.first { $0.id == selected } }

    func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Model, T>, _ value: T) { if self[keyPath: path] != value { self[keyPath: path] = value } }

    // MARK: The period

    func show(_ next: Period) {
        guard next != period else { return }
        earlier = (earlier + [period]).suffix(20); period = next; now = Date(); follow = next.isLive
        changed()
    }
    func back() { guard let last = earlier.popLast() else { return }; period = last; now = Date(); follow = last.isLive; changed() }
    private func changed() {
        past = []; pastText = [:]
        recount(); remember()
        if let choice { read(choice) }
        Task { await readLogs() }
    }
    var stripWindow: (from: Date, to: Date) {
        let day = 86400.0, first = digest.earliest ?? now - 7 * day, w = window
        let reach = [day, 7 * day, 30 * day].first { $0 >= period.length * 3.5 && w.from >= now - $0 } ?? max(day, now.timeIntervalSince(first))
        return (now - reach, now)
    }
    func recount() {
        digesting?.cancel()
        let w = window, strip = stripWindow
        digesting = Task {
            let d = await index.digest(from: w.from, to: w.to, columns: 30, stripFrom: strip.from, stripTo: strip.to, stripCount: 160)
            if !Task.isCancelled { set(\.digest, d) }
        }
    }
    /// Commands from the chats' records: a finished command's own log file is gone.
    func remember() {
        remembering?.cancel()
        let w = window, homes = codexHomes
        remembering = Task {
            _ = await digesting?.value
            let busy = digest.bars.compactMap { chat, bars in bars.last.map { (chat, $0.to) } }.sorted { $0.1 > $1.1 }.prefix(30).map(\.0), files = history
            var streams: [LogStream] = [], text: [Int: String] = [:]
            for chat in busy {
                guard !Task.isCancelled else { return }
                let file = files.first { $0.session == chat }, tool = Rules.harness(file?.harness ?? agent(session: chat)?.harness ?? ""), codex = tool == "Codex"
                guard let file, codex || tool == "Claude" else {
                    // Any other tool cmux runs, Ollama and OpenCode included: its session events hold the commands.
                    guard let a = agent(session: chat), let source, let events = try? await source(["acp", "session", "tail", a.id, "-n", "4000"]) else { continue }
                    let entries = await Task.detached { () -> [Entry] in var r = EventReader(); r.feed(events); return r.entries }.value
                    for e in entries where e.kind == .tool && !e.command.isEmpty && (e.at.map { $0 >= w.from && $0 <= w.to } ?? false) { let s = LogStream(entry: e, chat: chat); streams.append(s); text[s.id] = e.output }
                    continue
                }
                let list = await Task.detached(priority: .utility) { () -> [PastCommand] in
                    let path = file.path.hasSuffix(".jsonl") ? file.path : Transcript.codexPath(chat, homes: homes) ?? ""
                    return Transcript.commands(path, chat: chat, codex: codex, from: w.from, to: w.to).suffix(400).map { $0 }
                }.value
                for c in list { streams.append(c.stream); text[c.stream.id] = c.output }
            }
            guard !Task.isCancelled else { return }
            pastText = text; set(\.past, streams)
            await readLogs()
        }
    }
    var codexHomes: [String] {
        let accounts = home + "/.cmux/accounts"
        return [home + "/.codex"] + ((try? FileManager.default.contentsOfDirectory(atPath: accounts)) ?? []).filter { $0.hasPrefix("codex") }.map { "\(accounts)/\($0)" }
    }

    // MARK: Reading

    private func every(_ seconds: @escaping @MainActor () -> Double, _ work: @escaping @MainActor () async -> Void) {
        tasks.append(Task { while !Task.isCancelled { await work(); try? await Task.sleep(for: .seconds(seconds())) } })
    }
    func start(_ source: @escaping Source) {
        stop()
        self.source = source
        var basic = false
        every({ self.working.isEmpty ? 8 : 3 }) {
            do {
                if !basic {
                    do {
                        if let got = Parse.chats(Data(try await source(["acp", "ls", "--json"]).utf8), now: Date()) { self.show(got.agents, got.limits); return }
                    } catch is SourceRefused { basic = true }
                }
                if let got = Parse.statuses(Data(try await source(["agent", "list", "--json"]).utf8), now: Date()) { self.show(got, []) }
            } catch { self.set(\.problem, "Can't read your agents: \(error.localizedDescription)") }
        }
        every({ self.git.isEmpty ? 2 : 15 }) {
            var found: [String: Git] = [:]
            for folder in Set(self.agents.filter(self.active).map(\.folder)) where !folder.isEmpty {
                // macOS asks before an app reads these; a branch name is not worth a question.
                if ["Documents", "Desktop", "Downloads"].contains(where: { folder.hasPrefix("\(self.home)/\($0)") }) { continue }
                // GIT_OPTIONAL_LOCKS=0: never take the index lock an agent may need.
                if let out = await Self.output("/usr/bin/git", ["-C", folder, "status", "--porcelain=v2", "--branch", "--ignore-submodules=dirty"], ["GIT_OPTIONAL_LOCKS": "0"]) { found[folder] = Parse.git(out) }
            }
            self.set(\.git, found)
        }
        var first = true
        every({ self.history.isEmpty ? 2 : self.working.isEmpty ? 30 : 8 }) {
            if let text = try? await source(["acp", "chats", "list", "--json", "-n", "2000"]), let list = Parse.history(Data(text.utf8)) { self.set(\.history, list) }
            let path = self.home + "/.acpmux/ledger/turns.jsonl", homes = self.codexHomes
            let turns = await Task.detached { Parse.ledger((try? String(contentsOfFile: path, encoding: .utf8)) ?? "") }.value
            // Claude's and Codex's own records are finer; the ledger covers the rest.
            let direct = Set(self.history.filter { ["Claude", "Codex"].contains(Rules.harness($0.harness)) }.map(\.session)), names = Dictionary(self.agents.map { ($0.id, $0.agent) }, uniquingKeysWith: { a, _ in a })
            await self.index.set(ledger: turns.compactMap { t in let chat = names[t.id] ?? t.id; return direct.contains(chat) ? nil : Turn(id: chat, start: t.start, end: t.end, family: t.family, tools: t.tools, tokens: t.tokens) })
            let files = self.history.filter { direct.contains($0.session) }.sorted { ($0.created ?? $0.updated) < ($1.created ?? $1.updated) }
            // Newest day first on a fresh start, so the graphs fill at once; older chats follow.
            for part in first ? [files.filter { Date().timeIntervalSince($0.updated) < 86400 }, files.filter { Date().timeIntervalSince($0.updated) >= 86400 }] : [files] {
                let index = self.index
                let new = await Task.detached(priority: .utility) { await index.read(part.map { f in
                    let codex = Rules.harness(f.harness) == "Codex"
                    return ActivityIndex.Source(chat: f.session, path: f.path.hasSuffix(".jsonl") ? f.path : Transcript.codexPath(f.session, homes: homes) ?? f.path, codex: codex)
                }) }.value
                if new || first { self.recount(); _ = await self.digesting?.value }
                if first, !part.isEmpty { self.remember() }
            }
            first = false
        }
        every({ self.period.isLive ? 20 : 3600 }) { self.recount() }
        every({ 90 }) { if self.period.isLive, !self.past.isEmpty { self.remember() } }
        every({ 0.7 }) { await self.readLogs() }
        every({ 1.5 }) { await self.readOthers() }
        every({ self.period.isLive && (!self.loaded || !self.working.isEmpty || !self.running.isEmpty) ? 1 : 15 }) { self.now = Date() }
        var before = System.ticks(), lines = 0
        every({ 5 }) {
            if self.samples.isEmpty { self.samples = await self.store.load() }
            let ticks = System.ticks(), total = await self.logs.total
            let sample = Sample(at: Date(), cpu: System.busy(before, ticks), memory: System.memory(), lines: Double(total - lines) * 12) // a minute's worth
            before = ticks; lines = total
            self.samples.append(sample)
            if self.samples.count > 600_000 { self.samples.removeFirst(100_000) }
            // A line every 15 seconds is plenty for the past.
            if self.keepsSamples, self.samples.count % 3 == 0 {
                let last = self.samples.suffix(3)
                await self.store.add(Sample(at: sample.at, cpu: last.map(\.cpu).reduce(0, +) / 3, memory: sample.memory, lines: last.map(\.lines).reduce(0, +) / 3))
            }
        }
        Task { await logs.watch() }
    }
    func stop() { (tasks + [reader, digesting, remembering].compactMap { $0 }).forEach { $0.cancel() }; tasks = []; Task { await logs.stop() } }

    private func show(_ list: [Agent], _ limits: [Limit]) {
        set(\.agents, list); set(\.limits, limits); set(\.problem, nil); set(\.loaded, true)
    }

    // MARK: Logs

    func readLogs() async {
        var list = await logs.scan()
        for (id, reader) in others { list += Self.streams(reader, chat: agent(id: id)?.agent ?? id) }
        set(\.streams, list)
        let shown = shown
        if follow, period.isLive, let first = shown.first, first.id != selected { selected = first.id }
        if selected == nil || !shown.contains(where: { $0.id == selected }) { selected = shown.first?.id }
        set(\.logText, await text(selected))
    }
    private func text(_ id: Int?) async -> String {
        guard let id else { return "" }
        if let past = pastText[id] { return past }
        if id < 0 { for reader in others.values { if let e = reader.entries.first(where: { LogStream.number($0.id) == id }) { return e.output } } }
        return await logs.text(id)
    }
    /// Harnesses that keep no log files say what their commands print in cmux's session events.
    private func readOthers() async {
        guard let source else { return }
        for a in agents where (a.state == .working || others[a.id] != nil && Date().timeIntervalSince(a.updated) < 10) && !["Claude", "Chief", "Cloud"].contains(Rules.harness(a.harness)) {
            var reader = others[a.id] ?? EventReader()
            let more = reader.last > 0 ? ["--since", "\(reader.last)", "-n", "1000"] : ["-n", "400"]
            guard let text = try? await source(["acp", "session", "tail", a.id] + more) else { continue }
            reader.feed(text); others[a.id] = reader
        }
    }
    static func streams(_ reader: EventReader, chat: String) -> [LogStream] {
        reader.entries.filter { $0.kind == .tool && !$0.command.isEmpty }.map { LogStream(entry: $0, chat: chat) }
    }
    func pick(_ id: Int) { follow = false; selected = id; Task { logText = await text(id) } }
    func choose(_ agent: String?) { who = agent; selected = shown.first?.id; Task { await readLogs() } }

    // MARK: The chosen session

    func select(_ next: Choice?) {
        guard next != choice else { return }
        choice = next; entries = []; reader?.cancel(); reading = false
        guard let next else { return choose(nil) }
        switch next {
        case let .agent(id): choose(agent(id: id)?.agent)
        case let .sub(_, chat): choose(agent(id: chat)?.agent)
        case let .past(key): choose(history.first { $0.id == key }?.session)
        }
        read(next)
    }
    func select(session: String) {
        if let a = agent(session: session) ?? agent(id: session) { select(.agent(a.id)) } else if let c = history.first(where: { $0.session == session }) { select(.past(c.id)) }
    }
    /// Follows a session without joining it: cmux's event log, or the tool's own record. Nothing is sent.
    private func read(_ choice: Choice) {
        reader?.cancel(); reading = true
        let w = window, live = period.isLive, homes = codexHomes
        reader = Task {
            defer { if !Task.isCancelled { reading = false } }
            var chat: Agent?, file: PastChat?, sub: String?
            switch choice {
            case let .agent(id): chat = agent(id: id); file = history.first { $0.session == chat?.agent }
            case let .sub(id, parent): chat = agent(id: parent); file = history.first { $0.session == chat?.agent }; sub = id
            case let .past(key): file = history.first { $0.id == key }; chat = file.flatMap { agent(session: $0.session) }
            }
            if live, let chat, let source {
                var events = EventReader(sub: sub), size = 600
                while !Task.isCancelled {
                    let more = events.last > 0 ? ["--since", "\(events.last)", "-n", "2000"] : ["-n", "\(size)"]
                    guard let text = try? await source(["acp", "session", "tail", chat.id] + more) else { break }
                    let next = events
                    events = await Task.detached { var e = next; e.feed(text); return e }.value
                    // A long chat's newest events can be all bookkeeping: look further back once or twice.
                    if events.entries.count < 12, size < 5400, text.utf8.reduce(0, { $1 == 10 ? $0 + 1 : $0 }) >= size { size *= 3; events = EventReader(sub: sub); continue }
                    if events.entries.isEmpty { break }
                    set(\.entries, events.entries); reading = false
                    try? await Task.sleep(for: .seconds((agent(id: chat.id)?.state ?? .idle) == .idle ? 3 : 1))
                }
                if Task.isCancelled || !events.entries.isEmpty { return }
            }
            if !live, let chat, let source, !["Claude", "Codex", "OpenCode"].contains(Rules.harness(chat.harness)) {
                guard let text = try? await source(["acp", "session", "tail", chat.id, "-n", "6000"]) else { return }
                let list = await Task.detached { () -> [Entry] in var r = EventReader(sub: sub); r.feed(text); return r.entries }.value
                if !Task.isCancelled { set(\.entries, list.filter { $0.at.map { $0 >= w.from && $0 <= w.to } ?? false }) }
                return
            }
            guard let file else { return }
            var stamp = Date.distantPast
            while !Task.isCancelled {
                let harness = Rules.harness(file.harness)
                let (list, at) = await Task.detached { () -> ([Entry]?, Date) in
                    var path = file.path
                    if harness == "Codex", !path.hasSuffix(".jsonl") { path = Transcript.codexPath(file.session, homes: homes) ?? path }
                    if let sub { path = Transcript.subagent(path, tool: sub.components(separatedBy: "/").last ?? sub) ?? "" }
                    let changed = ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast
                    if changed == stamp { return (nil, stamp) }
                    switch harness {
                    case "OpenCode": let all = Transcript.openCode(path, session: file.session); return (live ? all : all.filter { $0.at.map { $0 >= w.from && $0 <= w.to } ?? false }, changed)
                    case "Codex": return (live ? Transcript.codex(path) : Transcript.entries(path, codex: true, from: w.from, to: w.to), changed)
                    case "Claude": return (live ? Transcript.claude(path) : Transcript.entries(path, codex: false, from: w.from, to: w.to), changed)
                    default: return ([], changed)
                    }
                }.value
                guard !Task.isCancelled else { return }
                if let list { set(\.entries, list) }
                stamp = at; reading = false
                if !live { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    nonisolated static func output(_ tool: String, _ arguments: [String], _ extra: [String: String] = [:]) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: tool); process.arguments = arguments
                process.environment = ProcessInfo.processInfo.environment.merging(extra) { $1 }
                process.standardOutput = pipe; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: nil) }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                done.resume(returning: process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
        }
    }
}
/// cmux keeps this from the app at its access level; a plainer source is used instead.
struct SourceRefused: Error {}

enum System {
    static func ticks() -> [Double] {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        return ok == KERN_SUCCESS ? [Double(info.cpu_ticks.0), Double(info.cpu_ticks.1), Double(info.cpu_ticks.2), Double(info.cpu_ticks.3)] : [0, 0, 0, 0]
    }
    static func busy(_ a: [Double], _ b: [Double]) -> Double {
        let d = zip(b, a).map { max(0, $0 - $1) }, total = d.reduce(0, +)
        return total > 0 ? (total - d[2]) / total * 100 : 0 // user, system, idle, nice
    }
    /// The system's own memory pressure figure: "free" memory alone always looks full on a Mac.
    static func memory() -> Double {
        var level: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 ? Double(100 - level) : 0
    }
}
