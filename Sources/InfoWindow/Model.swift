// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import InfoCore
import SwiftUI

struct Tip: Equatable { var text: String; var at: CGPoint }
enum Choice: Equatable { case place(String), agent(String), sub(String, chat: String), past(String) }
enum Page { case overview, motion }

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
    @Published var page = Page.overview
    // The period, and the ones before it.
    @Published private(set) var period = Period.live(86400)
    @Published private(set) var earlier: [Period] = []
    // Agents and history.
    /// Folds the person set; anything else opens by itself while something in it is going on.
    @Published var folds: [String: Bool] = [:]
    @Published var everyFold: Bool?
    @Published var renaming: String?
    @Published var made: [MadeFile] = []
    @Published var madeKind: MadeFile.Kind?
    @Published var peek: (file: MadeFile, at: CGPoint)?
    @Published var cores: [Double] = []
    @Published var net: [(down: Double, up: Double)] = []
    @Published var ram: (used: Double, all: Double) = (0, 1)
    @Published var notice: String?
    @Published var tells = UserDefaults.standard.bool(forKey: "tells") { didSet { UserDefaults.standard.set(tells, forKey: "tells") } }
    /// How far back the list has been scrolled; the graphs reach there with it.
    private var base: Period?
    @Published var finished: Set<String> = []
    @Published var places: [Place] = []
    @Published var homes: [String: String] = [:]
    @Published var byPlace = true
    // What was used and made, from the same records as the logs.
    @Published var uses: [ToolUse] = []
    @Published var marks: [InfoCore.Mark] = []
    @Published var tool: String?
    @Published var pulls: [Pull] = []
    @Published var pullNote: String?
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
    @Published var logsFollowChoice = true

    let logs: LogReader, index = ActivityIndex(), store: SampleStore, home: String
    var open: (URL) -> Void = { _ in }, copy: (String) -> Void = { _ in }, keepsSamples = false
    /// The `gh` command, for the state of pull requests; nil when it is not installed.
    var gh: String? = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }
    let scene = SceneModel()
    private var source: Source?, tasks: [Task<Void, Never>] = [], reader: Task<Void, Never>?, digesting: Task<Void, Never>?, remembering: Task<Void, Never>?
    private var pastText: [Int: String] = [:], others: [String: EventReader] = [:], memory: [String: Memory] = [:], shownIn: [String: String] = [:], closings: [String: Date] = [:], repos: [String: String] = [:], feeds: [String: EventReader] = [:]
    private var touched: [String: Set<String>] = [:]
    private struct Memory { var from: Date, upto: Date, entries: [Entry] }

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
    var closed: Set<String> {
        func live(_ a: Agent) -> Bool { a.state != .idle || a.subs.contains(where: \.running) }
        var ids: Set<String> = [], busy: Set<String> = []
        for a in agents where live(a) { busy.insert("place/\(homes[a.id] ?? "")"); var up: String? = a.id, n = 0; while let id = up, n < 20 { busy.insert(id); up = agent(id: id)?.startedBy ?? agent(id: id)?.forkedFrom; n += 1 } }
        for id in Set(homes.values).map({ "place/\($0)" }) + agents.map(\.id) where !(folds[id] ?? everyFold ?? busy.contains(id)) { ids.insert(id) }
        return ids
    }
    func fold(_ id: String, open: Bool) { folds[id] = open }
    func foldAll(open: Bool) { folds = [:]; everyFold = open }
    func active(_ a: Agent) -> Bool {
        if let base { return a.state != .idle || now.timeIntervalSince(a.updated) < base.length }
        if digest.minutes[a.agent] != nil || digest.minutes[a.id] != nil { return true }
        guard period.isLive else { return false }
        return a.state != .idle || a.subs.contains(where: \.running) || (digest.bars.isEmpty && now.timeIntervalSince(a.updated) < 2 * 86400)
    }
    var tree: [TreeRow] { byPlace && !places.isEmpty ? Tree.grouped(agents, places: places, homes: homes, closed: closed, finished: finished, keep: active) : Tree.rows(agents, closed: closed, finished: finished, keep: active) }
    func place(_ id: String) -> Place? { id.isEmpty ? Place.none : places.first { $0.id == id } }
    func agents(in place: String) -> [Agent] { agents.filter { homes[$0.id] == place } }

    /// The sessions the choice covers; nil when nothing is chosen, so everything shows.
    var scope: Set<String>? {
        switch choice {
        case let .place(id): Set(agents(in: id).flatMap { [$0.agent, $0.id] })
        case let .agent(id), let .sub(_, id): agent(id: id).map { [$0.agent, $0.id] }
        case let .past(key): history.first { $0.id == key }.map { [$0.session] }
        case nil: nil
        }
    }
    var scopeName: String? {
        switch choice {
        case let .place(id): place(id)?.name
        case let .agent(id), let .sub(_, id): agent(id: id)?.title
        case let .past(key): history.first { $0.id == key }.map(name)
        case nil: nil
        }
    }
    func inScope(_ chat: String?) -> Bool { scope.map { s in chat.map(s.contains) ?? false } ?? true }

    /// The detailed timeline: the last ten hours of the period, or all of a shorter one.
    var zoom: (from: Date, to: Date) { let w = window; return (max(w.from, w.to - 36_000), w.to) }
    var zoomMarks: [InfoCore.Mark] {
        let z = zoom
        var list = marks.filter { $0.at >= z.from && $0.at <= z.to && inScope($0.chat) }
        for c in history where inScope(c.session) { if let at = c.created, at >= z.from, at <= z.to { list.append(.init(chat: c.session, kind: .start, text: "Session started", at: at)) } }
        for (id, at) in closings where at >= z.from && at <= z.to { let chat = agent(id: id)?.agent ?? id; if inScope(chat), digest.minutes[chat] != nil { list.append(.init(chat: chat, kind: .close, text: "Tab closed", at: at)) } }
        return list
    }
    struct ToolSum: Identifiable { var id: String, kind: ToolUse.Kind, name: String, count: Int, failed: Int, details: [String] }
    var toolSums: [ToolSum] {
        Dictionary(grouping: uses.filter { inScope($0.chat) }, by: \.id).map { id, list in
            let details = Dictionary(grouping: list.map(\.detail).filter { !$0.isEmpty }) { $0 }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map { "\($0.key), \($0.value.count)" }
            return ToolSum(id: id, kind: list[0].kind, name: list[0].name, count: list.count, failed: list.filter(\.failed).count, details: details)
        }.sorted { ($0.count, $1.name) > ($1.count, $0.name) }
    }
    /// Pull requests of the chosen agents: linked in their chats, or from a branch they work on.
    var pullsShown: [Pull] {
        let w = window, order: [Pull.State: Int] = [.open: 0, .draft: 1, .merged: 2, .closed: 3, .unknown: 4]
        var list = pulls
        if let scope {
            let mine = agents.filter { scope.contains($0.agent) }, links = Set(mine.flatMap(\.pulls) + scope.flatMap { touched[$0] ?? [] }), branches = Set(mine.compactMap { a in repos[a.folder].flatMap { repo in (git[a.folder]?.branch ?? a.branch).map { "\(repo) \($0)" } } })
            list = list.filter { links.contains($0.id) || branches.contains("\($0.repo) \($0.branch)") }
        }
        if !period.isLive { list = list.filter { ($0.created ?? .distantPast) <= w.to && ($0.updated ?? .distantFuture) >= w.from } }
        return list.sorted { (order[$0.state]!, $1.updated ?? .distantPast) < (order[$1.state]!, $0.updated ?? .distantPast) }
    }
    var madeShown: [MadeFile] { let w = window; return made.filter { f in (scope == nil || !f.chats.isDisjoint(with: scope!)) && f.at >= w.from && (madeKind == nil ? f.kind != .code : f.kind == madeKind) } }

    // MARK: Doing things in cmux, each from a click

    var isPreview: () -> Bool = { false }
    private func say(_ text: String) { notice = text; Task { try? await Task.sleep(for: .seconds(6)); if notice == text { notice = nil } } }
    /// Opening beside and renaming need more than reading. cmux asks the person, once, on a card of its own.
    var mayAct: () async -> Bool = { true }
    private func allowed(_ what: String) async -> Bool {
        say("cmux may ask you to allow this, on a card at the top right of its window.")
        if await mayAct() { notice = nil; return true }
        say("\(what) needs “control” access, and cmux did not get a yes. Click again to be asked again."); return false
    }
    private func run(_ arguments: [String]) async -> String? {
        guard let source else { return nil }
        do { return try await source(arguments) } catch { say("cmux did not do that: \(error.localizedDescription)"); return nil }
    }
    func rename(_ a: Agent, to name: String) {
        renaming = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != a.title else { return }
        Task {
            guard await allowed("Renaming") else { return }
            names[a.agent] = name; UserDefaults.standard.set(names, forKey: "names") // the title shows here even where the tool keeps its own
            agents = named(agents)
            _ = await run(["acp", "session", "rename", a.id, name])
        }
    }
    func rename(_ p: Place, to name: String) {
        renaming = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != p.name, !p.ref.isEmpty else { return }
        Task { if await allowed("Renaming"), await run(["workspace", p.ref, "rename", name]) != nil, let i = places.firstIndex(where: { $0.id == p.id }) { places[i].name = name } }
    }
    private var names = UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:]
    private func named(_ list: [Agent]) -> [Agent] { list.map { a in var a = a; if let n = names[a.agent] { a.title = n }; return a } }

    /// Opens a file in the pane on the right of this one: the same pane each time, made when there is none.
    func preview(_ file: MadeFile) {
        peek = nil
        Task {
            guard await allowed("Opening a file beside this pane") else { return }
            // cmux's browser tab shows pictures, video, sound, PDF and pages by itself.
            let plain = [.image, .video, .audio, .page].contains(file.kind) || file.name.lowercased().hasSuffix(".pdf")
            let page = plain ? URL(fileURLWithPath: file.id) : await Viewer.page(for: file)
            guard let pane = await sidePane() else { return say("cmux did not open a pane beside this one.") }
            if let page { _ = await run(["tab", "create", "browser", "--pane", pane, "--url", page.absoluteString, "--name", file.name]) }
            else { _ = await run(["file", "open", "--target", pane, "--path", file.id]) }
            if let spare { self.spare = nil; _ = await run(["tab", spare, "close"]) }
        }
    }
    private var side: String?, spare: String?
    private func sidePane() async -> String? {
        struct Tab: Decodable { var store_tab: String?, pid: Int? }
        struct State: Decodable { var tabs: [String: Tab] }
        struct Shot: Decodable { struct T: Decodable { var id: String, pane_id: String }; struct P: Decodable { var id: String }; var tabs: [T], panes: [P] }
        struct Made: Decodable { struct V: Decodable { var pane_id: String?, tab_id: String? }; var value: V }
        guard let text = await run(["agents", "snapshot"]), let shot = try? JSONDecoder().decode(Shot.self, from: Data(text.utf8)) else { return nil }
        if let side, shot.panes.contains(where: { $0.id == side }) { return side }
        guard let own = await run(["--json", "helper", "state"]), let state = try? JSONDecoder().decode(State.self, from: Data(own.utf8)),
              let tab = state.tabs.values.first(where: { $0.pid == Int(getpid()) })?.store_tab, let pane = shot.tabs.first(where: { $0.id == tab })?.pane_id,
              let split = await run(["--json", "pane", pane, "split", "--right"]), let made = try? JSONDecoder().decode(Made.self, from: Data(split.utf8)) else { return nil }
        side = made.value.pane_id; spare = made.value.tab_id // the new pane starts with a terminal, which goes once the file is there
        return side
    }

    var limitsShown: [Limit] { scope.map { s in limits.filter { !$0.chats.isDisjoint(with: s) } } ?? Array(limits.prefix(5)) }
    /// All recorded time, as a period that slides with now.
    var longest: TimeInterval { max(86400, now.timeIntervalSince(digest.earliest ?? now - 2_592_000)) }
    var isLongest: Bool { period.isLive && period.length > 2_592_000 }
    /// Every past chat below the agents, newest first. A fixed period keeps to itself.
    var earlierChats: [PastChat] {
        let words = search.lowercased().split(separator: " "), w = window, inTree = Set(agents.filter { search.isEmpty && active($0) }.map(\.agent))
        return history.filter { c in
            !inTree.contains(c.session) && (harness == nil || Rules.harness(c.harness) == harness) && (period.isLive || digest.minutes[c.session] != nil || (c.updated >= w.from && (c.created ?? c.updated) <= w.to))
                && words.allSatisfy { "\(name(c)) \(c.folder) \(c.preview)".lowercased().contains($0) }
        }
    }
    /// The list was scrolled to a chat this old: the graphs reach back to it too.
    func reached(_ date: Date) {
        guard period.isLive, search.isEmpty, choice == nil, date < window.from else { return }
        stretching?.cancel()
        stretching = Task { try? await Task.sleep(for: .seconds(0.6)); guard !Task.isCancelled, period.isLive else { return }
            if base == nil { base = period }
            let day = 86400.0, next = Period.live((ceil(now.timeIntervalSince(date) / day) + 1) * day)
            if next.length > period.length { period = next; now = Date(); changed(keepsList: true) }
        }
    }
    private var stretching: Task<Void, Never>?
    var isStretched: Bool { base != nil }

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
    /// The logs of the period and choice. Sorted only when something changed: this is asked for all the time.
    @Published private(set) var shown: [LogStream] = []
    @Published private(set) var commandCount = 0
    private struct Filter: Equatable { var streams: [LogStream], past: Int, pastLast: Int?, search: String, who: String?, scope: Set<String>?, tool: String?, from: Int, to: Int }
    private var filtered: Filter?
    private func refilter() {
        let w = window, scope = logsFollowChoice ? scope : nil, tool = tool, who = who
        let key = Filter(streams: streams, past: past.count, pastLast: past.last?.id, search: logSearch, who: who, scope: scope, tool: tool, from: Int(w.from.timeIntervalSince1970 / 60), to: Int(w.to.timeIntervalSince1970 / 60))
        guard key != filtered else { return }
        filtered = key
        let known = Set(streams.compactMap(\.call)), words = logSearch.lowercased().split(separator: " ")
        let all = (streams + past.filter { $0.call.map { !known.contains($0) } ?? true }).filter { $0.last >= w.from && $0.started <= w.to.addingTimeInterval(60) }
        set(\.commandCount, all.filter { !$0.extra }.count)
        let some = all.filter { s in (scope == nil || s.agent.map(scope!.contains) ?? false) && (who == nil || s.agent == who) && (tool == nil ? !s.extra : s.tools.contains(tool!)) && words.allSatisfy { "\(s.name) \(s.command)".lowercased().contains($0) } }
        set(\.shown, Array(some.sorted { ($0.state == .running ? 0 : 1, $1.last, $1.id) < ($1.state == .running ? 0 : 1, $0.last, $0.id) }.prefix(300)))
    }
    var running: [LogStream] { streams.filter { $0.state == .running } }
    var current: LogStream? { streams.first { $0.id == selected } ?? past.first { $0.id == selected } }

    func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Model, T>, _ value: T) { if self[keyPath: path] != value { self[keyPath: path] = value } }

    // MARK: The period

    func show(_ next: Period) {
        guard next != period || base != nil else { return }
        base = nil
        earlier = (earlier + [period]).suffix(20); period = next; now = Date(); follow = next.isLive
        changed()
    }
    func back() { guard let last = earlier.popLast() else { return }; base = nil; period = last; now = Date(); follow = last.isLive; changed() }
    private func changed(keepsList: Bool = false) {
        past = []; pastText = [:]; uses = []; marks = []; memory = [:]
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
        let w = window, strip = stripWindow, only = scope
        digesting = Task {
            let d = await index.digest(from: w.from, to: w.to, columns: 30, stripFrom: strip.from, stripTo: strip.to, stripCount: 160, only: only)
            if !Task.isCancelled { set(\.digest, d) }
        }
    }
    /// Commands, marks and tools from the chats' records: a finished command's own log file is gone.
    /// Each record is read once; after that only its newest minutes are read again.
    func remember() {
        remembering?.cancel()
        let w = window, homes = codexHomes, most = period.length > 172_800 ? 12 << 20 : 64 << 20
        remembering = Task {
            _ = await digesting?.value
            let busy = digest.minutes.keys.compactMap { chat in files[chat].map { (chat, $0) } }.sorted { $0.1.updated > $1.1.updated }.prefix(30)
            for (chat, file) in busy {
                guard !Task.isCancelled else { return }
                let tool = Rules.harness(file.harness), codex = tool == "Codex", had = memory[chat]
                if let had, file.updated < had.upto - 60 { continue }
                let from = had.map { max(w.from, $0.upto - 900) } ?? w.from
                var fresh: [Entry]
                if codex || tool == "Claude" {
                    fresh = await Task.detached(priority: .utility) {
                        let path = file.path.hasSuffix(".jsonl") ? file.path : Transcript.codexPath(chat, homes: homes) ?? ""
                        return Transcript.all(path, codex: codex, from: from, to: w.to, most: most)
                    }.value
                } else if let a = agent(session: chat), let source, let events = try? await source(["acp", "session", "tail", a.id, "-n", "4000"]) {
                    // Any other tool cmux runs, Ollama and OpenCode included: its session events hold the same.
                    fresh = await Task.detached { () -> [Entry] in var r = EventReader(); r.feed(events); return r.entries }.value.filter { $0.at.map { $0 >= from && $0 <= w.to } ?? false }
                } else { continue }
                guard !Task.isCancelled else { return }
                let kept = had?.entries.filter { $0.at.map { $0 < from } ?? false } ?? [], known = Set(kept.map(\.id))
                fresh = fresh.filter { !known.contains($0.id) }
                memory[chat] = Memory(from: w.from, upto: min(Date(), w.to), entries: kept + fresh)
            }
            await publish()
        }
    }
    private var files: [String: PastChat] { Dictionary(history.map { ($0.session, $0) }, uniquingKeysWith: { a, _ in a }) }
    private func publish() async {
        let all = memory.mapValues(\.entries), known = files, repos = repos
        for (chat, entries) in all {
            let repo = known[chat].flatMap { repos[$0.folder] }
            touched[chat, default: []].formUnion(entries.filter { $0.command.contains("gh pr") || $0.command.contains("gh  pr") }.flatMap { Pull.touched($0.command, output: $0.output, repo: repo) })
        }
        let (streams, text, uses, marks, beats) = await Task.detached(priority: .utility) { () -> ([LogStream], [Int: String], [ToolUse], [InfoCore.Mark], [Beat]) in
            var streams: [LogStream] = [], text: [Int: String] = [:], uses: [ToolUse] = [], marks: [InfoCore.Mark] = [], beats: [Beat] = []
            for (chat, entries) in all {
                for e in entries {
                    if let b = Beat(e, chat: chat) { beats.append(b) }
                    guard e.kind == .tool, let at = e.at else { continue }
                    let used = ToolUse.uses(e, chat: chat)
                    uses += used
                    if !e.command.isEmpty || !used.isEmpty { let s = LogStream(entry: e, chat: chat); streams.append(s); text[s.id] = e.output }
                    let kinds = e.status == "failed" ? [] : InfoCore.Mark.kinds(e.command)
                    for k in kinds { marks.append(.init(chat: chat, kind: k, text: e.title, at: e.end ?? at)) }
                    if kinds.isEmpty, let u = used.first(where: { $0.kind != .local }) ?? used.first { marks.append(.init(chat: chat, kind: .tool, text: u.name, at: at)) }
                }
            }
            return (streams, text, uses, marks, beats.sorted { $0.at < $1.at })
        }.value
        guard !Task.isCancelled else { return }
        let places = known.mapValues(\.folder), allEntries = all
        let made = await Task.detached(priority: .utility) { () -> [MadeFile] in
            var all: [String: MadeFile] = [:]
            for (chat, entries) in allEntries { for f in MadeFile.made(entries, chat: chat, folder: places[chat] ?? "") { if all[f.id] != nil { all[f.id]!.chats.formUnion(f.chats) } else { all[f.id] = f } } }
            return all.values.sorted { $0.at > $1.at }
        }.value
        set(\.made, made)
        pastText = text; set(\.past, streams); set(\.uses, uses); set(\.marks, marks); scene.replay(beats)
        await readLogs()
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
        every({ self.working.isEmpty ? 10 : 4 }) {
            do {
                if !basic {
                    do {
                        if let got = Parse.chats(Data(try await source(["acp", "ls", "--json"]).utf8), now: Date()) { self.show(got.agents, got.limits); return }
                    } catch is SourceRefused { basic = true }
                }
                if let got = Parse.statuses(Data(try await source(["agent", "list", "--json"]).utf8), now: Date()) { self.show(got, []) }
            } catch { self.set(\.problem, self.isPreview() ? "This is a new build. Click Use This Build above to let it show your agents." : "Can't read your agents: \(error.localizedDescription)") }
        }
        every({ self.git.isEmpty ? 2 : 15 }) {
            var found: [String: Git] = [:]
            for folder in Set(self.agents.filter(self.active).map(\.folder)) where !folder.isEmpty {
                if self.asks(folder) { continue }
                // GIT_OPTIONAL_LOCKS=0: never take the index lock an agent may need.
                if let out = await Self.output("/usr/bin/git", ["-C", folder, "status", "--porcelain=v2", "--branch", "--ignore-submodules=dirty"], ["GIT_OPTIONAL_LOCKS": "0"]) { found[folder] = Parse.git(out) }
            }
            self.set(\.git, found)
        }
        var first = true, waits = 0
        every({ first ? 1 : self.working.isEmpty ? 30 : 8 }) {
            // The ledger knows sessions by cmux's id and the records by the tool's: without the agents
            // that tie the two together, the same work would count twice.
            if !self.loaded, waits < 15 { waits += 1; return }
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
            if !self.history.isEmpty { first = false }
        }
        every({ self.period.isLive ? 20 : 3600 }) { self.recount() }
        every({ 25 }) { if self.period.isLive, !self.memory.isEmpty { self.remember() } }
        every({ self.places.isEmpty ? 2 : 10 }) {
            guard let text = try? await source(["agents", "snapshot"]), let got = Parse.places(Data(text.utf8)) else { return }
            self.shownIn = got.shown; self.set(\.places, got.places); self.settle()
        }
        every({ 60 }) { if let text = try? await source(["closed", "list", "--json"]), let got = Parse.closings(Data(text.utf8)) { self.closings = got } }
        every({ self.pulls.isEmpty && self.pullNote == nil ? 5 : 180 }) { await self.readPulls() }
        every({ 1 }) { await self.readScene() }
        every({ 1 }) { await self.readLogs() }
        every({ 1.5 }) { await self.readOthers() }
        every({ self.loaded ? 10 : 1 }) { self.now = Date() }
        var before = System.ticks(), lines = 0, lastFlow: (down: Double, up: Double)?
        every({ 5 }) {
            if self.samples.isEmpty { self.samples = await self.store.load() }
            let ticks = System.ticks(), total = await self.logs.total
            let sample = Sample(at: Date(), cpu: System.busy(before, ticks), memory: System.memory(), lines: Double(total - lines) * 12) // a minute's worth
            before = ticks; lines = total
            self.samples.append(sample)
            self.set(\.cores, System.cores()); self.ram = System.ram()
            let flow = System.network()
            if let old = lastFlow { self.net = Array((self.net + [(down: max(0, flow.down - old.down) / 5, up: max(0, flow.up - old.up) / 5)]).suffix(60)) }
            lastFlow = flow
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
        set(\.agents, named(list)); set(\.limits, limits); set(\.problem, nil); set(\.loaded, true)
        settle()
    }
    private func settle() { set(\.homes, Tree.homes(agents, places: places, shown: shownIn)) }

    /// Asks GitHub, through the person's own `gh`, for the pull requests of the repositories agents work in.
    private func readPulls() async {
        let links = agents.flatMap(\.pulls).compactMap(Pull.init(link:))
        guard loaded else { return }
        guard let gh else { set(\.pulls, links); return set(\.pullNote, "Install GitHub's gh command to see their state.") }
        for folder in Set(agents.filter(active).map(\.folder)) where repos[folder] == nil && !folder.isEmpty && !asks(folder) {
            repos[folder] = await Self.output("/usr/bin/git", ["-C", folder, "remote", "get-url", "origin"]).flatMap(Pull.repo(remote:)) ?? ""
        }
        let names = Set(repos.values.filter { !$0.isEmpty } + links.map(\.repo)).sorted().prefix(12)
        var found: [Pull] = [], failed = 0
        for repo in names {
            let list = await Self.output(gh, ["pr", "list", "-R", repo, "--state", "all", "--limit", "30", "--json", "number,title,state,isDraft,url,headRefName,createdAt,updatedAt"]).flatMap { Pull.list(Data($0.utf8)) }
            if let list { found += list } else { failed += 1 }
        }
        let known = Set(found.map(\.id))
        set(\.pulls, found + links.filter { !known.contains($0.id) })
        set(\.pullNote, failed == 0 ? "" : failed == names.count ? "GitHub did not answer. Is gh signed in?" : "\(Rules.plural(failed, "repository")) did not answer.".replacingOccurrences(of: "repositorys", with: "repositories"))
    }
    /// macOS asks before an app reads these; a branch name is not worth a question.
    private func asks(_ folder: String) -> Bool { ["Documents", "Desktop", "Downloads"].contains { folder.hasPrefix("\(home)/\($0)") } }

    /// What working agents do right now, for the view that moves.
    private func readScene() async {
        guard page == .motion, period.isLive, let source else { return }
        for a in agents where a.state == .working || feeds[a.id] != nil && Date().timeIntervalSince(a.updated) < 15 {
            let first = feeds[a.id] == nil
            var reader = feeds[a.id] ?? EventReader()
            guard let text = try? await source(["acp", "session", "tail", a.id] + (first ? ["-n", "200"] : ["--since", "\(reader.last)", "-n", "600"])) else { continue }
            reader.feed(text); feeds[a.id] = reader
            scene.live(reader.entries.suffix(80).compactMap { Beat($0, chat: a.agent) }, first: first)
        }
    }

    // MARK: Logs

    func readLogs() async {
        var list = await logs.scan()
        for (id, reader) in others { list += Self.streams(reader, chat: agent(id: id)?.agent ?? id) }
        set(\.streams, list)
        refilter()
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
    func choose(_ agent: String?) { who = agent; selected = nil; Task { await readLogs() } }

    // MARK: The chosen session

    func select(_ next: Choice?) {
        guard next != choice else { return }
        choice = next; entries = []; reader?.cancel(); reading = false; who = nil; logsFollowChoice = true; follow = period.isLive
        recount()
        Task { await readLogs() }
        guard let next else { return }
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
            case .place: return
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
    private static var coreTicks: [[Double]] = []
    /// How busy each core was since the last time this was asked.
    @MainActor static func cores() -> [Double] {
        var n: natural_t = 0, info: processor_info_array_t?, size: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &info, &size) == KERN_SUCCESS, let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        let now = (0..<Int(n)).map { i in (0..<4).map { Double(UInt32(bitPattern: info[i * 4 + $0])) } }, old = coreTicks
        coreTicks = now
        return now.indices.map { old.indices.contains($0) ? busy(old[$0], now[$0]) : 0 }
    }
    static func ram() -> (used: Double, all: Double) {
        var v = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        return (ok == KERN_SUCCESS ? Double(UInt64(v.internal_page_count) - UInt64(min(v.internal_page_count, v.purgeable_count)) + UInt64(v.wire_count) + UInt64(v.compressor_page_count)) * Double(vm_kernel_page_size) : 0, Double(ProcessInfo.processInfo.physicalMemory))
    }
    /// Bytes in and out of the Mac's own network ports since it started, from the kernel's 64-bit counters.
    static func network() -> (down: Double, up: Double) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0, down = 0.0, up = 0.0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0 else { return (0, 0) }
        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &data, &size, nil, 0) == 0 else { return (0, 0) }
        data.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= size {
                let head = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                guard head.ifm_msglen > 0 else { break }
                if Int32(head.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= size {
                    let m = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(m.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") { down += Double(m.ifm_data.ifi_ibytes); up += Double(m.ifm_data.ifi_obytes) }
                }
                at += Int(head.ifm_msglen)
            }
        }
        return (down, up)
    }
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
