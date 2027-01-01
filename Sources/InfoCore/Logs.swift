// SPDX-License-Identifier: GPL-3.0-or-later
import CoreServices
import Foundation

public struct LogStream: Identifiable, Equatable, Sendable {
    public enum State: Sendable { case running, finished, failed }
    public var id: Int, path: String, agent: String?, name: String, command = "", started: Date, last: Date
    public var state: State, exit: Int? = nil, size = 0, lines = 0, call: String? = nil
    /// The tools it used, by `ToolUse.id`. A call that is no shell command, such as an MCP tool's, is `extra`.
    public var tools: [String] = [], extra = false
    /// A command known from a session's events or record, not from a log file.
    public init(entry e: Entry, chat: String, path: String = "") {
        let open = e.isRunning && Date().timeIntervalSince(e.at ?? .distantPast) < 1800
        id = Self.number(e.id); self.path = path; agent = chat; name = e.title; command = e.command
        started = e.at ?? Date(); last = e.end ?? (open ? Date() : e.at ?? Date()); state = e.status == "failed" ? .failed : open ? .running : .finished
        size = e.output.utf8.count; lines = e.output.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }; call = e.id
        tools = ToolUse.uses(e, chat: chat).map(\.id); extra = e.command.isEmpty
        if extra { command = [e.tool, e.detail].filter { !$0.isEmpty }.joined(separator: " ") }
    }
    public init(id: Int, path: String, agent: String?, name: String, started: Date, last: Date, state: State) { self.id = id; self.path = path; self.agent = agent; self.name = name; self.started = started; self.last = last; self.state = state }
    public static func number(_ id: String) -> Int { -abs(id.hashValue % (1 << 40)) - 1 }
}

/// Follows the files running commands write to, under the agents' shared temp folders.
/// Only reads. A finished command deletes its file, so lines are copied as they appear.
public actor LogReader {
    struct Entry { var stream: LogStream; var offset: UInt64; var text = ""; var call: String?; var redirects: [String] = []; var isCommand: Bool; var closed = false }
    static let keep = 160_000, most = 120, quiet: TimeInterval = 600
    let root: String, home: String, uid = getuid(), files = FileManager.default
    var entries: [String: Entry] = [:], ignored: Set<String> = [], transcripts: [String: String] = [:]
    var folders: [(tasks: String, slug: String, agent: String)] = [], foldersAt = Date.distantPast, next = 1
    public private(set) var total = 0
    var watcher: Watcher?

    public init(root: String = "/private/tmp", home: String = NSHomeDirectory()) { self.root = root; self.home = home }

    /// New *.log files anywhere in the temp folder, beside the commands' own output.
    public func watch() {
        guard watcher == nil else { return }
        watcher = Watcher(root) { [weak self] paths in Task { await self?.found(paths) } }
    }
    public func stop() { watcher = nil }

    func found(_ paths: [String]) {
        for path in paths where path.hasSuffix(".log") && entries[path] == nil && !ignored.contains(path) {
            if path.range(of: "node_modules|node-compile-cache|/\\.git/|/Default/|shared_proto_db|leveldb|/\\d{6}\\.log$", options: [.regularExpression, .caseInsensitive]) != nil { continue }
            add(path, agent: nil, slug: "", name: nil, command: false)
        }
    }

    public func scan() -> [LogStream] {
        let now = Date()
        if now.timeIntervalSince(foldersAt) > (folders.isEmpty ? 2 : 10) { folders = findFolders(); foldersAt = now }
        for f in folders {
            for name in (try? files.contentsOfDirectory(atPath: f.tasks)) ?? [] where name.hasSuffix(".output") {
                let path = f.tasks + "/" + name
                if entries[path] == nil, !ignored.contains(path) { add(path, agent: f.agent, slug: f.slug, name: nil, command: true) }
            }
        }
        for (path, entry) in entries where !entry.closed {
            pull(path)
            for file in entry.redirects {
                let real = file.hasPrefix("/tmp/") ? "/private" + file : file
                if entries[real] != nil || add(real, agent: entry.stream.agent, slug: "", name: "\((file as NSString).lastPathComponent), from: \(entry.stream.name)", command: false) { entries[path]?.redirects.removeAll { $0 == file } }
            }
        }
        return entries.values.map(\.stream).sorted { ($0.state == .running ? 0 : 1, $1.last) < ($1.state == .running ? 0 : 1, $0.last) }
    }
    public func text(_ id: Int) -> String { entries.values.first { $0.stream.id == id }?.text ?? "" }

    @discardableResult func add(_ path: String, agent: String?, slug: String, name: String?, command: Bool) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        let now = Date(), born = Date(timeIntervalSince1970: Double(st.st_birthtimespec.tv_sec) + Double(st.st_birthtimespec.tv_nsec) / 1e9), changed = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec))
        // Only plain files of this user: never follow a link another program could point elsewhere.
        guard st.st_mode & S_IFMT == S_IFREG, st.st_uid == uid, now.timeIntervalSince(changed) < 86400 else { ignored.insert(path); return false }
        let stream = LogStream(id: next, path: path, agent: agent, name: name ?? (path as NSString).lastPathComponent, started: born, last: changed, state: now.timeIntervalSince(changed) < Self.quiet ? .running : .finished)
        next += 1
        var entry = Entry(stream: stream, offset: UInt64(max(0, Int(st.st_size) - 64_000)), isCommand: command)
        if command, let agent {
            let used = Set(entries.values.filter { $0.stream.agent == agent }.compactMap(\.call))
            // The end of the transcript names a new command; an older one is further back.
            if let call = Rules.match(calls(agent, slug, 1 << 20), born: born, used: used) ?? Rules.match(now.timeIntervalSince(born) > 60 ? calls(agent, slug, 1 << 25) : [], born: born, used: used) {
                entry.call = call.id; entry.stream.call = call.id
                entry.stream.command = String(Rules.mask(call.command).prefix(4000))
                entry.stream.name = call.description.isEmpty ? String(Rules.line(call.command).prefix(90)) : Rules.line(call.description)
                entry.redirects = Rules.redirects(call.command)
            }
        }
        entries[path] = entry
        pull(path)
        if entries.count > Self.most, let old = entries.filter({ $0.value.stream.state != .running && $0.key != path }).min(by: { $0.value.stream.last < $1.value.stream.last }) { entries[old.key] = nil; ignored.insert(old.key) }
        return true
    }

    func pull(_ path: String) {
        guard var e = entries[path] else { return }
        defer { entries[path] = e }
        guard let file = FileHandle(forReadingAtPath: path) else { // removed: the command finished
            e.closed = true
            if e.stream.state == .running { e.stream.state = .finished }
            return
        }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        if size < e.offset { e.offset = 0 }
        e.stream.size = Int(size)
        if size > e.offset, (try? file.seek(toOffset: e.offset)) != nil, let data = try? file.read(upToCount: 256_000), !data.isEmpty {
            e.offset += UInt64(data.count)
            let chunk = Rules.mask(Rules.log(String(decoding: data, as: UTF8.self))), lines = chunk.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
            e.text = String((e.text + chunk).suffix(Self.keep))
            e.stream.lines += lines; total += lines
            if let when = (try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date { e.stream.last = when }
        }
        if e.isCommand, let code = Rules.exitCode(String(e.text.suffix(200))) { e.stream.exit = code; e.stream.state = code == 0 ? .finished : .failed; e.closed = true }
        else if e.stream.state == .running, Date().timeIntervalSince(e.stream.last) > Self.quiet, !e.isCommand { e.stream.state = .finished; e.closed = true }
    }

    func list(_ path: String) -> [String] { ((try? files.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }.map { path + "/" + $0 } }
    /// Every `<project>/<agent session>/tasks` folder under the agents' temp folders.
    func findFolders() -> [(tasks: String, slug: String, agent: String)] {
        var projects = ["\(root)/claude-\(uid)"]
        for host in list("\(root)/acpmux-\(uid)/t") { projects += list(host).map { $0 + "/claude-\(uid)" } }
        return projects.flatMap(list).flatMap { slug in list(slug).compactMap { agent in
            files.fileExists(atPath: agent + "/tasks") ? (agent + "/tasks", (slug as NSString).lastPathComponent, (agent as NSString).lastPathComponent) : nil
        } }
    }
    func calls(_ agent: String, _ slug: String, _ most: UInt64) -> [Rules.Call] {
        if transcripts[agent] == nil {
            let configs = [home + "/.claude"] + list(home + "/.cmux/accounts")
            transcripts[agent] = configs.map { "\($0)/projects/\(slug)/\(agent).jsonl" }.first(where: files.fileExists(atPath:))
        }
        guard let path = transcripts[agent] else { return [] }
        // A subagent's commands are in its own record beside the chat's.
        return ([path] + Transcript.subagents(path, since: Date() - 3600)).flatMap { name -> [Rules.Call] in
            guard let file = FileHandle(forReadingAtPath: name) else { return [] }
            defer { try? file.close() }
            let size = (try? file.seekToEnd()) ?? 0
            try? file.seek(toOffset: size > most ? size - most : 0)
            return Parse.calls(String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self))
        }
    }
}

/// File events below a folder, off the main thread.
final class Watcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let found: @Sendable ([String]) -> Void
    init(_ path: String, found: @escaping @Sendable ([String]) -> Void) {
        self.found = found
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, paths, _, _ in
            Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue().found(unsafeBitCast(paths, to: NSArray.self) as? [String] ?? [])
        }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes))
        if let stream { FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "info-window.files")); FSEventStreamStart(stream) }
    }
    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}
