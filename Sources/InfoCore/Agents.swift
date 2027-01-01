// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct Sub: Identifiable, Equatable, Sendable {
    public var id: String, title: String, state: String
    public var running: Bool { state == "running" }
    public var tool: String { id.components(separatedBy: "/").last ?? id }
}
public struct Agent: Identifiable, Equatable, Sendable {
    public enum State: Int, Sendable { case input, failed, working, idle }
    public var id: String, agent: String, title: String, state: State, model: String?, effort: String?, folder: String
    public var branch: String?, step: String, since: Date?, updated: Date, last: String
    public var subagents = 0, background = 0, unread = false, context: Int? = nil, window: Int? = nil, pulls: [String] = [], link: String? = nil
    public var harness = "claude", startedBy: String? = nil, forkedFrom: String? = nil, starter = "", created: Date? = nil, turns = 0, tokens: Int? = nil, subs: [Sub] = [], viewers = 0, ended: String? = nil, place: String? = nil, servers: [String: Bool] = [:]
    public var family: Family { Family(model: model) }
    public var project: String { (folder as NSString).lastPathComponent }
}
/// One usage window of an account, and the chats that run on that account.
public struct Limit: Identifiable, Equatable, Sendable { public var id: String, label: String, used: Double, resets: Date?, chats: Set<String> = [] }
public struct Git: Equatable, Sendable {
    public var branch: String?, changed = 0, ahead = 0, behind = 0
    public var summary: String { [changed > 0 ? "\(changed) changed" : nil, ahead > 0 ? "\(ahead) to push" : nil, behind > 0 ? "\(behind) behind" : nil].compactMap { $0 }.joined(separator: ", ") }
}
public struct Turn: Equatable, Sendable {
    public var id: String, start: Date, end: Date?, family: Family, tools: Int, tokens: Int
    public init(id: String, start: Date, end: Date?, family: Family, tools: Int, tokens: Int) { self.id = id; self.start = start; self.end = end; self.family = family; self.tools = tools; self.tokens = tokens }
}

public enum Parse {
    static func date(_ value: Any?) -> Date? {
        guard let n = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init), n > 0 else { return nil }
        return Date(timeIntervalSince1970: n < 1e12 ? n : n / 1000)
    }

    /// The session that started this one, when an agent did.
    static func by(_ s: [String: Any]) -> String? {
        let made = s["createdBy"] as? [String: Any]
        return s["startedBy"] as? String ?? s["spawnedBy"] as? String ?? (made?["kind"] as? String == "agent" ? made?["session"] as? String : nil)
    }

    /// `cmux acp ls --json`: every chat, with its model, branch, step, context and usage limits.
    public static func chats(_ data: Data, now: Date) -> (agents: [Agent], limits: [Limit])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["sessions"] as? [[String: Any]] else { return nil }
        var agents: [Agent] = [], limits: [String: Limit] = [:]
        for s in list {
            let turn = s["turn"] as? [String: Any], stats = s["usageStats"] as? [String: Any], family = s["family"] as? String ?? s["harness"] as? String ?? "agent"
            for w in (s["usageLimits"] as? [String: Any])?["windows"] as? [[String: Any]] ?? [] {
                let used = (w["usedPercent"] as? NSNumber)?.doubleValue ?? 0, resets = date(w["resetsAt"]), id = w["id"] as? String ?? ""
                if let resets, resets < now { continue }
                let key = "\(family)/\(id)/\(resets.map { Int(($0.timeIntervalSince1970 / 600).rounded()) } ?? 0)"
                var limit = limits[key] ?? Limit(id: key, label: "\(family.capitalized) \(id)", used: used, resets: resets)
                limit.used = max(limit.used, used); limit.chats.insert(s["agentSessionId"] as? String ?? "")
                limits[key] = limit
            }
            let updated = date(s["updatedAt"]) ?? .distantPast, working = s["indicator"] as? String == "working"
            let waiting = (s["pendingPermissions"] as? Int ?? 0) > 0 || !(s["waitingOn"] is NSNull? || s["waitingOn"] == nil) || date(s["inputSince"]) != nil
            let folder = s["cwd"] as? String ?? "", title = Rules.line(s["title"] as? String)
            let step = (turn?["wchan"] as? [String: Any])?["title"] as? String ?? turn?["activity"] as? String
            agents.append(Agent(
                id: s["sessionId"] as? String ?? UUID().uuidString, agent: s["agentSessionId"] as? String ?? "", title: title.isEmpty ? Rules.line(s["name"] as? String) : title,
                state: waiting ? .input : working ? .working : s["stuckError"] is String ? .failed : .idle, model: s["model"] as? String, effort: s["effort"] as? String, folder: folder,
                branch: s["gitBranch"] as? String, step: Rules.step(Rules.mask(Rules.line(step))), since: date(turn?["startedAt"]), updated: updated,
                last: String(Rules.mask(Rules.line((s["lastMessage"] as? [String: Any])?["text"] as? String)).prefix(240)), subagents: s["subagentsRunning"] as? Int ?? 0, background: s["bgTasksRunning"] as? Int ?? 0,
                unread: s["unread"] as? Bool ?? false, context: stats?["contextTokens"] as? Int, window: stats?["contextWindow"] as? Int, pulls: s["pullRequests"] as? [String] ?? [], link: s["agent_link"] as? String,
                harness: s["harness"] as? String ?? "", startedBy: by(s), forkedFrom: s["parentId"] as? String, starter: (s["createdBy"] as? [String: Any])?["kind"] as? String ?? "", created: date(s["createdAt"]), turns: s["turnCount"] as? Int ?? 0, tokens: stats?["tokens24h"] as? Int,
                subs: (s["recentSubagents"] as? [[String: Any]] ?? []).compactMap { r in (r["id"] as? String).map { Sub(id: $0, title: Rules.line(r["title"] as? String), state: r["state"] as? String ?? "") } }, viewers: s["attached"] as? Int ?? 0,
                ended: ((s["lastTurn"] as? [String: Any])?["status"] as? String).flatMap { $0 == "completed" ? nil : $0 }, place: (s["createdBy"] as? [String: Any])?["workspace"] as? String,
                servers: Dictionary((s["mcpServers"] as? [[String: Any]] ?? []).map { (($0["name"] as? String ?? "").replacingOccurrences(of: "claude.ai ", with: ""), $0["status"] as? String == "connected") }, uniquingKeysWith: { a, b in a || b })))
        }
        return (agents.sorted { ($0.state.rawValue, $1.updated) < ($1.state.rawValue, $0.updated) }, limits.values.sorted { $0.used > $1.used })
    }

    /// `cmux agent list --json`: the plainer status list, for a cmux that keeps the one above from this app.
    public static func statuses(_ data: Data, now: Date) -> [Agent]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.compactMap { s in
            let extra = s["extra"] as? [String: Any], working = s["state"] as? String == "working", updated = date(s["updated_at_ms"]) ?? .distantPast
            guard now.timeIntervalSince(updated) < 2 * 86400 else { return nil }
            let agent = s["agent_session_id"] as? String ?? extra?["agent_session_id"] as? String ?? "", folder = s["cwd"] as? String ?? ""
            let id = (s["address"] as? String ?? agent).replacingOccurrences(of: "acp:", with: "")
            let title = Rules.line(s["title"] as? String ?? s["name"] as? String)
            return Agent(id: id, agent: agent, title: title.isEmpty ? (folder as NSString).lastPathComponent : title, state: s["state"] as? String == "input" ? .input : working ? .working : .idle, model: s["model"] as? String, effort: nil, folder: folder, branch: nil, step: "", since: nil, updated: updated, last: "")
        }.sorted { ($0.state.rawValue, $1.updated) < ($1.state.rawValue, $0.updated) }
    }

    /// cmux's ledger of finished turns, for the charts.
    public static func ledger(_ text: String) -> [Turn] {
        text.split(separator: "\n").compactMap { line in
            guard line.contains("\"t\":\"u\""), let u = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let end = date(u["at"]), let id = u["sid"] as? String else { return nil }
            return Turn(id: id, start: end - ((u["wallMs"] as? NSNumber)?.doubleValue ?? 0) / 1000, end: end, family: Family(model: u["model"] as? String), tools: u["toolCalls"] as? Int ?? 0, tokens: u["outputTokens"] as? Int ?? 0)
        }
    }

    public static func git(_ text: String) -> Git {
        var git = Git()
        for line in text.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") { git.branch = String(line.dropFirst(14)) }
            else if line.hasPrefix("# branch.ab ") { let n = line.dropFirst(12).split(separator: " ").compactMap { Int($0) }; if n.count == 2 { git.ahead = n[0]; git.behind = -n[1] } }
            else if !line.hasPrefix("#") { git.changed += 1 }
        }
        return git
    }

    /// The shell commands a transcript says were started.
    public static func calls(_ text: String) -> [Rules.Call] {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return text.split(separator: "\n").compactMap { line in
            guard line.contains("\"call-started\""), line.contains("\"Bash\""), let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], d["name"] as? String == "Bash", let id = d["toolUseId"] as? String, let at = (d["timestamp"] as? String).flatMap(iso.date(from:)) else { return nil }
            let input = d["input"] as? [String: Any]
            return Rules.Call(id: id, at: at, command: input?["command"] as? String ?? "", description: input?["description"] as? String ?? "")
        }
    }
}
