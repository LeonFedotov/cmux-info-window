// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Reads a shell command well enough to know which programs it runs. What is only mentioned,
/// in a quoted text or a here-document, is not run.
public enum Shell {
    public static func runs(_ command: String) -> [[String]] {
        var lines: [String] = [], end: String?
        for line in command.components(separatedBy: "\n") {
            if let stop = end { if line.trimmingCharacters(in: .whitespaces) == stop { end = nil }; continue }
            if let r = line.range(of: "<<-?\\s*[\"']?([A-Za-z_][A-Za-z0-9_]*)[\"']?", options: .regularExpression) {
                end = line[r].trimmingCharacters(in: CharacterSet(charactersIn: "<- \"'"))
                lines.append(line.replacingCharacters(in: r, with: " "))
            } else { lines.append(line) }
        }
        var parts: [[String]] = [], words: [String] = [], word = "", quote: Character?, has = false, escaped = false
        func endWord() { if has || !word.isEmpty { words.append(word) }; word = ""; has = false }
        func endPart() { endWord(); if !words.isEmpty { parts.append(words) }; words = [] }
        for c in lines.joined(separator: "\n") {
            if escaped { word.append(c); escaped = false; continue }
            if c == "\\", quote != "'" { escaped = true; continue }
            if let q = quote { if c == q { quote = nil } else { word.append(c) }; continue }
            switch c {
            case "\"", "'": quote = c; has = true
            case " ", "\t": endWord()
            case "\n", ";", "|", "&", "(", ")", "`": endPart()
            default: word.append(c)
            }
        }
        endPart()
        let lead: Set<String> = ["do", "then", "else", "if", "while", "until", "!", "{", "time", "command", "exec", "nohup", "env", "sudo", "xargs"]
        return parts.compactMap { part in
            var rest = part[...]
            while let first = rest.first, lead.contains(first) || first.range(of: "^[A-Za-z_][A-Za-z0-9_]*=", options: .regularExpression) != nil || first.hasSuffix("$") { rest = rest.dropFirst() }
            guard let first = rest.first, first.range(of: "^[~./$A-Za-z0-9_][A-Za-z0-9_./~+-]*$", options: .regularExpression) != nil else { return nil }
            return [(first as NSString).lastPathComponent] + rest.dropFirst()
        }
    }
    /// Programs every shell has; they say nothing about the work.
    static let plain: Set<String> = ["cd", "echo", "printf", "cat", "ls", "pwd", "head", "tail", "sed", "awk", "grep", "egrep", "rg", "ugrep", "find", "sort", "uniq", "wc", "cut", "tr", "tee", "true", "false", "test", "[", "[[", "sleep", "export", "set", "unset", "source", ".", "for", "in", "done", "fi", "case", "esac", "function", "return", "exit", "break", "continue", "local", "read", "wait", "kill", "pkill", "pgrep", "ps", "mkdir", "touch", "mv", "cp", "rm", "ln", "chmod", "stat", "file", "diff", "date", "which", "type", "basename", "dirname", "mktemp", "seq", "xargs", "sh", "bash", "zsh", "eval", "trap", "shift", "du", "df", "sips", "timeout", "}", "{", "realpath", "readlink", "less", "more", "jobs", "disown", "ulimit", "umask", "alias", "declare", "let", "nl", "paste", "comm", "column", "rev", "yes", "id", "whoami", "uname", "hostname", "open", "lsof", "top"]
    /// Codex can send a script instead of a command; its words are not programs.
    static func isScript(_ command: String) -> Bool { command.range(of: "^\\s*(await|const|let|var|async|function|store|text)\\b|=>|\\bawait tools\\.|console\\.log\\(", options: .regularExpression) != nil && command.range(of: "\\b(node|bun|deno)\\b", options: .regularExpression) == nil }
    public static func programs(_ command: String) -> [String] {
        guard !isScript(command) else { return [] }
        var found: [String] = []
        for run in runs(command) where !plain.contains(run[0]) && !found.contains(run[0]) && run[0].range(of: "^[a-z][a-z0-9_+-]+(\\.(sh|py|mjs|js|ts|rb|pl|[0-9]+))?$", options: .regularExpression) != nil { found.append(run[0]) }
        return found
    }
}

/// Something worth a mark on the timeline.
public struct Mark: Equatable, Sendable {
    /// In order of weight: when marks fall together, the first is drawn.
    public enum Kind: Int, CaseIterable, Sendable { case publish, merge, pull, commit, start, close, push, tool }
    public var chat: String, kind: Kind, text: String, at: Date
    public init(chat: String, kind: Kind, text: String, at: Date) { self.chat = chat; self.kind = kind; self.text = text; self.at = at }

    /// The commits, pull requests and publishes a command made.
    public static func kinds(_ command: String) -> [Kind] {
        var found: [Kind] = []
        for run in Shell.runs(command) {
            let program = run[0]
            // Options before the word that says what to do: git -C folder commit, npm --prefix x publish.
            var words: [String] = [], skip = false
            for w in run.dropFirst() { if skip { skip = false; continue }; if w.hasPrefix("-") { skip = ["-C", "-c", "-R", "--repo", "--prefix", "--cwd", "--dir", "--filter"].contains(w); continue }; words.append(w) }
            let verb = words.first ?? "", next = words.dropFirst().first ?? "", kind: Kind?
            switch (program, verb) {
            case ("git", "commit"): kind = .commit
            case ("git", "push"), ("docker", "push"): kind = program == "docker" ? .publish : .push
            case ("gh", "pr"): kind = next == "create" ? .pull : next == "merge" ? .merge : nil
            case ("gh", "release"), ("gh", "repo"): kind = next == "create" ? .publish : nil
            case ("npm", "publish"), ("pnpm", "publish"), ("yarn", "publish"), ("bun", "publish"), ("cargo", "publish"), ("twine", "upload"): kind = run.contains("--dry-run") ? nil : .publish
            case ("npx", _), ("pnpx", _), ("bunx", _): kind = ["wrangler", "vercel", "netlify", "firebase"].contains(verb) && (words.contains("deploy") || run.contains("--prod")) ? .publish : nil
            case ("wrangler", _), ("netlify", _), ("firebase", _), ("fly", _), ("flyctl", _): kind = words.contains("deploy") ? .publish : nil
            case ("vercel", _): kind = run.contains("--prod") ? .publish : nil
            default: kind = program.range(of: "^(deploy|publish|release)[A-Za-z0-9_-]*\\.(sh|py|mjs|js)$", options: .regularExpression) != nil ? .publish : nil
            }
            if let kind, !found.contains(kind), !(run.contains("--help") || run.contains("--dry-run")) { found.append(kind) }
        }
        return found
    }
}

/// A tool beyond the agent's own: an MCP server, a plugin or skill, a service, or a program on this Mac.
public struct ToolUse: Equatable, Sendable {
    public enum Kind: Int, CaseIterable, Sendable { case mcp, plugin, web, local }
    public var id: String, kind: Kind, name: String, detail: String, chat: String, at: Date, call: String, failed: Bool

    public static func uses(_ e: Entry, chat: String) -> [ToolUse] {
        guard e.kind == .tool, let at = e.at else { return [] }
        func use(_ kind: Kind, _ name: String, _ detail: String = "") -> ToolUse { ToolUse(id: "\(kind)/\(name)", kind: kind, name: name, detail: detail, chat: chat, at: at, call: e.id, failed: e.status == "failed") }
        if e.tool.hasPrefix("mcp__") {
            let parts = e.tool.dropFirst(5).components(separatedBy: "__")
            let server = parts[0].replacingOccurrences(of: "claude_ai_", with: "").replacingOccurrences(of: "_", with: " ")
            // Some hosts name a server by an id alone.
            let bare = server.range(of: "^[0-9a-f]{8}-[0-9a-f-]{27}$", options: .regularExpression) != nil
            return [use(.mcp, bare ? "Unnamed server" : server, parts.dropFirst().joined(separator: "__"))]
        }
        if e.tool == "Skill", !e.detail.isEmpty {
            let parts = e.detail.components(separatedBy: ":")
            return [use(.plugin, parts[0], parts.dropFirst().joined(separator: ":"))]
        }
        if ["WebSearch", "WebFetch"].contains(e.tool) { return [use(.web, e.tool == "WebSearch" ? "Web search" : "Web pages")] }
        return Shell.programs(e.command).map { use(.local, $0) }
    }
}
extension Parse {
    /// `cmux closed list --json`: when each session's tab was closed.
    public static func closings(_ data: Data) -> [String: Date]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var found: [String: Date] = [:]
        for item in list {
            guard let at = date(item["closed_at_ms"]) else { continue }
            func walk(_ v: Any) {
                if let d = v as? [String: Any] {
                    if let s = (d["agent_session"] as? [String: Any])?["session"] as? String { found[s] = max(found[s] ?? at, at) }
                    d.values.forEach(walk)
                } else if let a = v as? [Any] { a.forEach(walk) }
            }
            walk(item)
        }
        return found
    }
}
