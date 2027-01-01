// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A cmux workspace.
public struct Place: Identifiable, Equatable, Sendable {
    public var id: String, name: String, index: Int
    /// What the cmux command calls it.
    public var ref = ""
    public init(id: String, name: String, index: Int, ref: String = "") { self.id = id; self.name = name; self.index = index; self.ref = ref }
    /// Where agents go whose workspace is closed or was never known.
    public static let none = Place(id: "", name: "No open workspace", index: .max)
}
extension Parse {
    /// `cmux agents snapshot`: the workspaces, and the one whose tab shows each session now.
    public static func places(_ data: Data) -> (places: [Place], shown: [String: String])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["workspaces"] as? [[String: Any]] else { return nil }
        func rows(_ key: String) -> [[String: Any]] { root[key] as? [[String: Any]] ?? [] }
        var keys: [String: String] = [:]
        let places = list.enumerated().compactMap { i, w -> Place? in
            guard let id = w["id"] as? String else { return nil }
            let key = (w["extra"] as? [String: Any])?["key"] as? String ?? id
            keys[id] = key
            return Place(id: key, name: Rules.line(w["name"] as? String), index: w["index"] as? Int ?? i, ref: id)
        }
        let screens = Dictionary(rows("screens").map { ($0["id"] as? String ?? "", $0["workspace_id"] as? String ?? "") }, uniquingKeysWith: { a, _ in a })
        let panes = Dictionary(rows("panes").map { ($0["id"] as? String ?? "", $0["screen_id"] as? String ?? "") }, uniquingKeysWith: { a, _ in a })
        var shown: [String: String] = [:]
        for tab in rows("tabs") {
            guard let session = tab["agent_session"] as? String, let key = keys[screens[panes[tab["pane_id"] as? String ?? ""] ?? ""] ?? ""] else { continue }
            shown[session] = key
        }
        return (places, shown)
    }
}
extension Tree {
    static func roots(_ agents: [Agent]) -> [String: Agent] {
        let all = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return all.mapValues { start in
            var at = start, seen: Set<String> = [start.id]
            while let up = [at.startedBy, at.forkedFrom].compactMap({ $0 }).first(where: { all[$0] != nil && !seen.contains($0) }) { at = all[up]!; seen.insert(up) }
            return at
        }
    }
    /// The workspace of each agent: where its tab is now, else where it was made. What an agent started stays with it.
    public static func homes(_ agents: [Agent], places: [Place], shown: [String: String]) -> [String: String] {
        let known = Set(places.map(\.id)), roots = roots(agents)
        func own(_ a: Agent) -> String? { [shown[a.id], shown[a.agent], a.place].compactMap { $0 }.first(where: known.contains) }
        return Dictionary(agents.map { a in (a.id, own(roots[a.id] ?? a) ?? own(a) ?? Place.none.id) }, uniquingKeysWith: { a, _ in a })
    }
    /// The tree once per workspace, the busiest workspace first.
    public static func grouped(_ agents: [Agent], places: [Place], homes: [String: String], closed: Set<String>, finished: Set<String>, keep: (Agent) -> Bool) -> [TreeRow] {
        let groups = Dictionary(grouping: agents) { homes[$0.id] ?? Place.none.id }
        let parts = (places + [.none]).compactMap { place -> (Place, [TreeRow], Int, Int, Int, Date)? in
            guard let list = groups[place.id] else { return nil }
            let rows = rows(list, closed: closed, finished: finished, keep: keep), shown = list.filter(keep)
            guard !rows.isEmpty else { return nil }
            return (place, rows, shown.filter { $0.state == .working }.count, shown.filter { $0.state == .input }.count, shown.count, shown.map(\.updated).max() ?? .distantPast)
        }
        func rank(_ p: (Place, [TreeRow], Int, Int, Int, Date)) -> Int { p.0 == .none ? 3 : p.3 > 0 ? 0 : p.2 > 0 ? 1 : 2 }
        return parts.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0.5 > $1.5 }.flatMap { place, rows, working, waiting, count, _ -> [TreeRow] in
            let id = "place/\(place.id)", open = !closed.contains(id)
            return [TreeRow(id: id, depth: 0, item: .place(place, working: working, waiting: waiting, count: count), children: count, open: open)] + (open ? rows : [])
        }
    }
}

public struct Pull: Identifiable, Equatable, Sendable {
    public enum State: String, Sendable { case open = "Open", draft = "Draft", merged = "Merged", closed = "Closed", unknown = "State unknown" }
    public var id: String, repo: String, number: Int, title: String, branch: String, state: State, created: Date?, updated: Date?
    public var name: String { "\(repo.components(separatedBy: "/").last ?? repo) #\(number)" }

    /// "https://github.com/owner/repo/pull/7" as its parts; nil for anything else.
    public init?(link: String) {
        guard let url = URL(string: link), url.scheme == "https", url.host() == "github.com", url.pathComponents.count == 5, url.pathComponents[3] == "pull", let n = Int(url.pathComponents[4]) else { return nil }
        id = link; repo = "\(url.pathComponents[1])/\(url.pathComponents[2])"; number = n; title = ""; branch = ""; state = .unknown
    }
    /// `gh pr list --json ...`
    public static func list(_ data: Data) -> [Pull]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter()
        return list.compactMap { d in
            guard var p = (d["url"] as? String).flatMap(Pull.init(link:)) else { return nil }
            p.title = Rules.line(d["title"] as? String); p.branch = d["headRefName"] as? String ?? ""
            switch d["state"] as? String { case "OPEN": p.state = d["isDraft"] as? Bool == true ? .draft : .open; case "MERGED": p.state = .merged; case "CLOSED": p.state = .closed; default: break }
            p.created = (d["createdAt"] as? String).flatMap(iso.date(from:)); p.updated = (d["updatedAt"] as? String).flatMap(iso.date(from:))
            return p
        }
    }
    /// The pull requests a command worked on: made, merged, edited or closed, not merely listed.
    public static func touched(_ command: String, output: String, repo: String?) -> [String] {
        var found: [String] = []
        for run in Shell.runs(command) where run[0] == "gh" && run.count > 2 && run[1] == "pr" && ["create", "merge", "edit", "close", "reopen", "ready", "comment", "review", "checkout"].contains(run[2]) {
            let named = run.firstIndex { ["-R", "--repo"].contains($0) }.flatMap { run.indices.contains($0 + 1) ? run[$0 + 1] : nil } ?? repo
            for word in run.dropFirst(3) {
                if Pull(link: word) != nil { found.append(word) } else if let n = Int(word), let named, !named.isEmpty { found.append("https://github.com/\(named)/pull/\(n)") }
            }
            if run[2] == "create", let r = output.range(of: "https://github\\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+", options: .regularExpression) { found.append(String(output[r])) }
        }
        return found
    }
    /// "owner/repo" of a GitHub remote, in any of the forms git accepts.
    public static func repo(remote: String) -> String? {
        guard let r = remote.range(of: "github\\.com[:/]+[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", options: .regularExpression) else { return nil }
        let parts = remote[r].split(whereSeparator: { ":/".contains($0) })
        return parts.count == 3 ? "\(parts[1])/\(parts[2].hasSuffix(".git") ? String(parts[2].dropLast(4)) : String(parts[2]))" : nil
    }
}

/// One thing that happened in a session, for the view that moves.
public struct Beat: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case prompt, message, thought, command, read, edit, search, fetch, agent, other }
    public var chat: String, kind: Kind, text: String, at: Date, end: Date?, failed: Bool, call: String
    public init(chat: String, kind: Kind, text: String = "", at: Date, end: Date? = nil, failed: Bool = false, call: String = "") { self.chat = chat; self.kind = kind; self.text = text; self.at = at; self.end = end; self.failed = failed; self.call = call }

    static func sort(tool: String) -> String {
        switch tool {
        case "Bash", "shell", "exec", "exec_command", "local_shell": "execute"
        case "Read", "NotebookRead": "read"
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch": "edit"
        case "Grep", "Glob", "ToolSearch": "search"
        case "WebFetch", "WebSearch": "fetch"
        case "Agent", "Task": "agent"
        default: "other"
        }
    }
    public init?(_ e: Entry, chat: String) {
        guard let at = e.at else { return nil }
        let kind: Kind
        switch e.kind {
        case .person: kind = .prompt
        case .agent: kind = .message
        case .thought: kind = .thought
        case .note: return nil
        case .tool: kind = e.sort == "execute" || e.sort.isEmpty && !e.command.isEmpty ? .command : Kind(rawValue: e.sort) ?? .other
        }
        self.init(chat: chat, kind: kind, text: String(Rules.line(e.kind == .tool ? e.title : e.text).prefix(70)), at: at, end: e.isRunning ? nil : e.end ?? at, failed: e.status == "failed", call: e.id)
    }
}
extension Transcript {
    public static func beats(_ path: String, chat: String, codex: Bool, from: Date, to: Date) -> [Beat] {
        let rows = slice(path, from: from, to: to)
        return (codex ? self.codex(rows, all: true) : claude(rows, all: true)).compactMap { Beat($0, chat: chat) }
    }
}
