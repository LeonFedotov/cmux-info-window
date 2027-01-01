// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SQLite3

/// One thing said or done in a session, for reading only.
public struct Entry: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case person, agent, thought, tool, note }
    public var id: String, kind: Kind, title = "", text = "", command = "", output = "", status = "", at: Date?, end: Date? = nil
    /// What a tool call does, in the words every harness shares: execute, read, edit, search, fetch, agent, other.
    public var sort = ""
    /// The tool's own name, and which skill it loaded when it is the one that loads skills.
    public var tool = "", detail = ""
    /// The file it wrote, when it is a tool that writes one.
    public var file = ""
    public init(id: String, kind: Kind, title: String = "", text: String = "", command: String = "", output: String = "", status: String = "", at: Date? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.text = text; self.command = command; self.output = output; self.status = status; self.at = at
    }
    public var isRunning: Bool { kind == .tool && (status == "pending" || status == "in_progress") }
}

/// Builds entries from cmux's session events, which are the same for every harness it runs.
/// `sub` picks one subagent's events; without it a subagent's are left out.
public struct EventReader: Sendable {
    public private(set) var entries: [Entry] = []
    public private(set) var last = 0
    var index: [String: Int] = [:], sub: String?
    static let keep = 400, output = 24_000
    public init(sub: String? = nil) { self.sub = sub }

    public mutating func feed(_ text: String) {
        for line in text.split(separator: "\n") {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let seq = d["seq"] as? Int, seq > last, let msg = d["msg"] as? [String: Any] else { continue }
            last = seq
            let at = Parse.date(d["at"]), params = msg["params"] as? [String: Any]
            let from = ((params?["_meta"] as? [String: Any])?["acpmux"] as? [String: Any])?["subagent"] as? String
            guard from == sub else { continue }
            if let update = params?["update"] as? [String: Any] { self.update(update, seq, at) }
            else if d["kind"] as? String == "user_message", let text = Self.said(msg) { add(Entry(id: "p\(seq)", kind: .person, text: Rules.mask(Rules.log(text)), at: at)) }
            else if d["kind"] as? String == "turn_result", let status = msg["status"] as? String, status != "completed" { add(Entry(id: "r\(seq)", kind: .note, text: "Turn ended: \(status)", at: at)) }
        }
        if entries.count > Self.keep { entries.removeFirst(entries.count - Self.keep); index = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) }) }
    }
    mutating func add(_ e: Entry) { index[e.id] = entries.count; entries.append(e) }

    /// The words of a prompt, wherever this kind of message keeps them.
    static func said(_ msg: [String: Any]) -> String? {
        let inner = ((msg["_meta"] as? [String: Any])?["_acpmuxMessage"] as? [String: Any])?["message"] as? [String: Any]
        for value in [inner?["text"], msg["text"], msg["prompt"], msg["content"], (msg["message"] as? [String: Any])?["content"]] {
            if let s = value as? String, !s.isEmpty { return s }
            let parts = (value as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }
        return nil
    }

    mutating func update(_ u: [String: Any], _ seq: Int, _ at: Date?) {
        let kind = u["sessionUpdate"] as? String ?? "", text = (u["content"] as? [String: Any])?["text"] as? String ?? ""
        switch kind {
        case "agent_message_chunk", "agent_thought_chunk", "user_message_chunk":
            let role: Entry.Kind = kind == "agent_message_chunk" ? .agent : kind == "agent_thought_chunk" ? .thought : .person
            let id = "\(kind)/\(u["messageId"] as? String ?? "")"
            // Chunks without an id belong to the message being written.
            if let i = index[id] ?? (u["messageId"] == nil && entries.last?.kind == role ? entries.count - 1 : nil) { entries[i].text += text }
            else if !text.isEmpty { add(Entry(id: u["messageId"] == nil ? "\(id)\(seq)" : id, kind: role, text: text, at: at)) }
        case "tool_call", "tool_call_update":
            guard let id = u["toolCallId"] as? String else { return }
            if index[id] == nil { add(Entry(id: id, kind: .tool, title: "Tool", status: "pending", at: at)) }
            var e = entries[index[id]!]
            let input = u["rawInput"] as? [String: Any]
            if let t = u["title"] as? String { e.title = Rules.step(Rules.line(t)) }
            if let s = u["status"] as? String { e.status = s }
            if e.tool.isEmpty { e.tool = ((u["_meta"] as? [String: Any])?["claude"] as? [String: Any])?["tool"] as? String ?? u["name"] as? String ?? (u["title"] as? String).flatMap { $0.hasPrefix("mcp__") ? $0 : nil } ?? "" }
            if let skill = input?["skill"] as? String { e.detail = skill }
            if let k = u["kind"] as? String { e.sort = ["delete": "edit", "move": "edit"][k] ?? k }
            if let c = input?["command"] as? String ?? (input?["command"] as? [String])?.joined(separator: " ") { e.command = String(Rules.mask(c).prefix(4000)) }
            if let more = ((u["_meta"] as? [String: Any])?["terminal_output_delta"] as? [String: Any])?["data"] as? String { e.output += Rules.mask(Rules.log(more)) }
            else {
                let whole = (u["content"] as? [[String: Any]] ?? []).compactMap { ($0["content"] as? [String: Any])?["text"] as? String ?? $0["newText"] as? String }.joined(separator: "\n")
                if !whole.isEmpty, whole.utf8.count >= min(e.output.utf8.count, Self.output) { e.output = Transcript.output(whole) }
            }
            e.output = String(e.output.suffix(Self.output)); e.title = Transcript.name(e.title, e.command)
            if !e.isRunning, e.end == nil { e.end = at }
            entries[index[id]!] = e
        default: return
        }
    }
}

/// Reads chats kept on disk by the tools themselves, for sessions cmux did not run.
public enum Transcript {
    static func rows(_ path: String, _ bytes: UInt64 = 4 << 20) -> [[String: Any]] {
        guard let file = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self).split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    static func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        return (value as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
    /// The shell command inside a Codex script: `tools.exec_command({cmd:"make"})` is "make".
    static func shell(_ script: String) -> String {
        guard let r = script.range(of: "\\bcmd:\\s*\"(?:[^\"\\\\]|\\\\.)*\"", options: .regularExpression), let quote = script[r].firstIndex(of: "\"") else { return script }
        return (try? JSONSerialization.jsonObject(with: Data(script[quote..<r.upperBound].utf8), options: .fragmentsAllowed) as? String) ?? script
    }
    /// What the command printed, out of the record Codex wraps it in.
    static func printed(_ text: String) -> String {
        guard text.contains("\"chunk_id\"") else { return text }
        let parts = text.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("{"), let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
            return d["output"] as? String
        }
        return parts.isEmpty ? text : parts.joined()
    }
    /// A name for a command nobody described: its own first line.
    static func name(_ given: String, _ command: String) -> String {
        let title = Rules.step(given), plain = ["Running a command", "exec", "shell", "exec_command", "local_shell", "Command", "Tool"]
        guard plain.contains(title), !command.isEmpty else { return title }
        let line = command.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") && !($0.hasPrefix("cd ") && !$0.contains("&&") && !$0.contains(";")) } ?? command
        return String(Rules.mask(Rules.line(line)).prefix(90))
    }
    /// The end of what a tool printed, cleaned. Cut first: outputs can be megabytes.
    static func output(_ s: String) -> String { String(Rules.mask(Rules.log(String(s.suffix(EventReader.output * 2)))).suffix(EventReader.output)) }
    static func time(_ value: Any?) -> Date? {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (value as? String).flatMap(iso.date(from:))
    }

    public static func claude(_ path: String) -> [Entry] { claude(rows(path)) }
    static func claude(_ rows: [[String: Any]], all: Bool = false) -> [Entry] {
        var entries: [Entry] = [], tools: [String: Int] = [:]
        for (n, d) in rows.enumerated() {
            guard let message = d["message"] as? [String: Any], let type = d["type"] as? String, d["isMeta"] as? Bool != true else { continue }
            let at = time(d["timestamp"]), person = type == "user" || message["role"] as? String == "user"
            // What the tool itself tells the model is not part of the conversation.
            func said(_ s: String) -> String { Rules.mask(Rules.log(s.replacingOccurrences(of: "<system-reminder>[\\s\\S]*?</system-reminder>", with: "", options: .regularExpression))).trimmingCharacters(in: .whitespacesAndNewlines) }
            if person, let s = message["content"] as? String { let words = said(s); if !words.isEmpty { entries.append(Entry(id: "\(n)", kind: .person, text: words, at: at)) }; continue }
            for (i, b) in (message["content"] as? [[String: Any]] ?? []).enumerated() {
                let id = "\(n).\(i)"
                switch b["type"] as? String {
                case "text": let words = said(b["text"] as? String ?? ""); if !words.isEmpty { entries.append(Entry(id: id, kind: person ? .person : .agent, text: words, at: at)) }
                case "thinking": if let t = b["thinking"] as? String, !t.isEmpty { entries.append(Entry(id: id, kind: .thought, text: t, at: at)) }
                case "tool_use":
                    let input = b["input"] as? [String: Any], name = b["name"] as? String ?? "Tool"
                    let about = input?["description"] as? String ?? (input?["skill"] as? String).map { "Skill \($0)" } ?? (input?["file_path"] as? String).map { "\(name) \(($0 as NSString).lastPathComponent)" } ?? Rules.step(name)
                    tools[b["id"] as? String ?? id] = entries.count
                    entries.append(Entry(id: b["id"] as? String ?? id, kind: .tool, title: Self.name(Rules.line(about), input?["command"] as? String ?? ""), command: String(Rules.mask(input?["command"] as? String ?? "").prefix(4000)), status: "in_progress", at: at))
                    entries[entries.count - 1].sort = Beat.sort(tool: name); entries[entries.count - 1].tool = name; entries[entries.count - 1].detail = input?["skill"] as? String ?? ""
                    if entries[entries.count - 1].sort == "edit" { entries[entries.count - 1].file = input?["file_path"] as? String ?? "" }
                case "tool_result":
                    if let j = tools[b["tool_use_id"] as? String ?? ""] { entries[j].output = output(text(b["content"])); entries[j].status = b["is_error"] as? Bool == true ? "failed" : "completed"; entries[j].end = at }
                default: break
                }
            }
        }
        return all ? entries : Array(entries.suffix(EventReader.keep))
    }

    public static func codex(_ path: String) -> [Entry] { codex(rows(path)) }
    static func codex(_ rows: [[String: Any]], all: Bool = false) -> [Entry] {
        var entries: [Entry] = [], tools: [String: Int] = [:]
        for (n, d) in rows.enumerated() where d["type"] as? String == "response_item" {
            guard let p = d["payload"] as? [String: Any], let type = p["type"] as? String else { continue }
            let at = time(d["timestamp"]), call = p["call_id"] as? String ?? "\(n)"
            switch type {
            case "message":
                let role = p["role"] as? String, words = text(p["content"])
                guard role == "assistant" || role == "user", !words.isEmpty, !words.hasPrefix("<environment_context>"), !words.hasPrefix("<user_instructions>") else { continue }
                entries.append(Entry(id: "\(n)", kind: role == "user" ? .person : .agent, text: Rules.mask(words), at: at))
            case "reasoning": let t = text(p["summary"]); if !t.isEmpty { entries.append(Entry(id: "\(n)", kind: .thought, text: t, at: at)) }
            case "function_call", "custom_tool_call", "local_shell_call":
                let raw = p["arguments"] as? String ?? p["input"] as? String ?? ""
                let input = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
                let command = input?["cmd"] as? String ?? input?["command"] as? String ?? (input?["command"] as? [String])?.joined(separator: " ") ?? ((p["action"] as? [String: Any])?["command"] as? [String])?.joined(separator: " ") ?? raw
                tools[call] = entries.count
                let plain = shell(command)
                entries.append(Entry(id: call, kind: .tool, title: name(p["name"] as? String ?? "Command", plain), command: String(Rules.mask(plain).prefix(4000)), status: "in_progress", at: at))
                entries[entries.count - 1].sort = Beat.sort(tool: p["name"] as? String ?? ""); entries[entries.count - 1].tool = p["name"] as? String ?? ""
            case "function_call_output", "custom_tool_call_output":
                if let j = tools[call] { entries[j].output = output(printed(text(p["output"]))); entries[j].status = "completed"; entries[j].end = at }
            default: break
            }
        }
        return all ? entries : Array(entries.suffix(EventReader.keep))
    }

    /// OpenCode keeps its chats in a database; it is opened read-only.
    public static func openCode(_ path: String, session: String) -> [Entry] {
        var db: OpaquePointer?, statement: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)
        let sql = "SELECT m.id, m.type, m.data, p.ordinal, p.data, m.time_created FROM session_message m LEFT JOIN session_part p ON p.message_id = m.id WHERE m.session_id = ?1 ORDER BY m.seq DESC, p.ordinal DESC LIMIT 800"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(statement, 1, session, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        func column(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
        var entries: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let type = column(1), at = Parse.date(NSNumber(value: sqlite3_column_int64(statement, 5))), id = "\(column(0)).\(column(3))"
            let part = try? JSONSerialization.jsonObject(with: Data(column(4).utf8)) as? [String: Any], whole = try? JSONSerialization.jsonObject(with: Data(column(2).utf8)) as? [String: Any]
            switch part?["type"] as? String {
            case "text": entries.append(Entry(id: id, kind: type == "user" ? .person : .agent, text: Rules.mask(part?["text"] as? String ?? ""), at: at))
            case "reasoning": entries.append(Entry(id: id, kind: .thought, text: part?["text"] as? String ?? "", at: at))
            case "tool":
                let state = part?["state"] as? [String: Any], input = state?["input"] as? [String: Any], status = state?["status"] as? String ?? ""
                entries.append(Entry(id: id, kind: .tool, title: name(part?["name"] as? String ?? "Tool", input?["command"] as? String ?? ""), command: String(Rules.mask(input?["command"] as? String ?? "").prefix(4000)), output: output(text(state?["content"]) + (state?["output"] as? String ?? "")), status: status == "running" ? "in_progress" : status == "error" ? "failed" : status, at: at))
            default:
                let words = text(whole?["text"] ?? whole?["content"])
                if type == "user", !words.isEmpty { entries.append(Entry(id: id, kind: .person, text: Rules.mask(words), at: at)) }
            }
        }
        return Array(entries.reversed().suffix(EventReader.keep))
    }

    /// A Claude subagent's own transcript, found by the tool call that started it.
    public static func subagent(_ chat: String, tool: String) -> String? {
        let folder = (chat as NSString).deletingPathExtension + "/subagents"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".meta.json") {
            guard let data = FileManager.default.contents(atPath: "\(folder)/\(name)"), let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any], meta["toolUseId"] as? String == tool else { continue }
            return "\(folder)/\(name.dropLast(10)).jsonl"
        }
        return nil
    }
}

/// A chat kept on this Mac, open or not, from any harness.
public struct PastChat: Identifiable, Equatable, Sendable {
    public var id: String, harness: String, session: String, title: String, folder: String, preview: String, messages: Int?, created: Date?, updated: Date, path: String
    public var project: String { (folder as NSString).lastPathComponent }
}
extension Parse {
    public static func history(_ data: Data) -> [PastChat]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["chats"] as? [[String: Any]] else { return nil }
        return list.compactMap { c in
            guard let key = c["key"] as? String, let session = c["sessionId"] as? String else { return nil }
            let preview = Rules.mask(Rules.replace(Rules.line(c["preview"] as? String), "^/?[a-z][a-z0-9]{0,9}>|<[^>]*$", "")), title = Rules.line(c["displayName"] as? String ?? c["title"] as? String)
            return PastChat(id: key, harness: c["harness"] as? String ?? "", session: session, title: title.isEmpty ? (preview.isEmpty ? "Untitled chat" : String(preview.prefix(80))) : title, folder: c["cwd"] as? String ?? "", preview: preview, messages: c["messageCount"] as? Int, created: date(c["createdMs"]), updated: date(c["updatedMs"]) ?? .distantPast, path: c["sourcePath"] as? String ?? "")
        }
    }
}

/// Who started whom.
public struct TreeRow: Identifiable, Equatable, Sendable {
    public enum Item: Equatable, Sendable { case place(Place, working: Int, waiting: Int, count: Int), agent(Agent), sub(Sub, chat: String), more(Int, chat: String) }
    public var id: String, depth: Int, item: Item, fork = false, children = 0, open = true
}
public enum Tree {
    public static func rows(_ agents: [Agent], closed: Set<String>, finished: Set<String>, keep: (Agent) -> Bool) -> [TreeRow] {
        let all = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func parent(_ a: Agent) -> String? { [a.startedBy, a.forkedFrom].compactMap { $0 }.first { $0 != a.id && all[$0] != nil } }
        // What was asked for, and everyone above it.
        var shown: Set<String> = []
        for a in agents where keep(a) {
            var next: String? = a.id
            while let id = next, shown.insert(id).inserted { next = parent(all[id]!) }
        }
        let list = agents.filter { shown.contains($0.id) }, groups = Dictionary(grouping: list) { parent($0) ?? "" }
        var rows: [TreeRow] = [], seen: Set<String> = []
        func busy(_ a: Agent) -> Int { ([a.state.rawValue] + (groups[a.id] ?? []).filter { !seen.contains($0.id) }.map(\.state.rawValue)).min()! }
        func hide(_ list: [Agent]) { for a in list where seen.insert(a.id).inserted { hide(groups[a.id] ?? []) } }
        func add(_ a: Agent, _ depth: Int) {
            guard seen.insert(a.id).inserted else { return } // a loop in the records never repeats a row
            let kids = (groups[a.id] ?? []).filter { !seen.contains($0.id) }, live = a.subs.filter(\.running), done = a.subs.filter { !$0.running }, open = !closed.contains(a.id)
            rows.append(TreeRow(id: a.id, depth: depth, item: .agent(a), fork: a.startedBy == nil && a.forkedFrom != nil, children: kids.count + a.subs.count, open: open))
            guard open else { return hide(kids) }
            for s in live { rows.append(TreeRow(id: s.id, depth: depth + 1, item: .sub(s, chat: a.id))) }
            for k in kids.sorted(by: order) { add(k, depth + 1) }
            if finished.contains(a.id) { for s in done { rows.append(TreeRow(id: s.id, depth: depth + 1, item: .sub(s, chat: a.id))) } }
            if !done.isEmpty { rows.append(TreeRow(id: a.id + "/more", depth: depth + 1, item: .more(done.count, chat: a.id), open: finished.contains(a.id))) }
        }
        func order(_ a: Agent, _ b: Agent) -> Bool { let x = busy(a), y = busy(b); return x != y ? x < y : a.updated > b.updated }
        for a in list.filter({ parent($0) == nil }).sorted(by: order) { add(a, 0) }
        for a in list where !seen.contains(a.id) { add(a, 0) }
        return rows
    }
}
