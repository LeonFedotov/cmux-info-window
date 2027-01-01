// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The series the charts colour, always in this order.
public enum Family: String, CaseIterable, Sendable {
    case opus, mythos, fable, gpt, other
    public init(model: String?) {
        let name = (model ?? "").lowercased()
        self = Family.allCases.first { $0 != .other && name.contains($0.rawValue) } ?? .other
    }
    public var title: String { self == .gpt ? "GPT" : rawValue.capitalized }
}

public enum Rules {
    static func replace(_ text: String, _ pattern: String, _ with: String) -> String {
        text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }

    /// Terminal codes out; a progress line that redraws itself keeps only its last state.
    public static func log(_ text: String) -> String {
        var t = text
        if t.utf8.contains(27) {
            t = replace(t, "\\x{1B}\\][^\\x{07}\\x{1B}]*(?:\\x{07}|\\x{1B}\\\\)", "")
            t = replace(t, "\\x{1B}\\[[0-?]*[ -/]*[@-~]", "")
            t = replace(t, "\\x{1B}[@-_]", "")
        }
        if t.utf8.contains(13) {
            t = t.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { line in
                line.utf8.contains(13) ? line.components(separatedBy: "\r").last { !$0.isEmpty } ?? "" : line
            }.joined(separator: "\n")
        }
        return t.utf8.contains { $0 < 32 && $0 != 9 && $0 != 10 || $0 == 127 } ? String(String.UnicodeScalarView(t.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 || $0 == "\t" || $0 == "\n" })) : t
    }

    /// A title or message as one plain line.
    public static func line(_ text: String?) -> String {
        var t = replace(log(text ?? ""), "<[^>]{0,200}>", "")
        t = replace(t, "\\*\\*|`", "")
        return replace(t, "\\s+", " ").trimmingCharacters(in: .whitespaces)
    }

    /// A reply as words: a card or drawing written in code keeps only what it says.
    public static func prose(_ text: String) -> String {
        guard text.contains("```") else { return text }
        var out: [String] = [], block: [String]?, kind = ""
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if let inside = block {
                    if ["html", "svg"].contains(kind) {
                        let bare = replace(replace(inside.joined(separator: "\n"), "(?s)<(style|script)[^>]*>.*?</\\1>", ""), "<[^>]*>", " ")
                        let words = bare.components(separatedBy: "\n").map { replace($0, "\\s+", " ").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        if kind == "html" { out += words.map { $0.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&") } } else { out.append("[Drawing]") }
                    } else if ["mermaid", "chart", "vega-lite"].contains(kind) { out.append("[Chart]") } else { out += inside }
                    block = nil
                } else { block = []; kind = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() }
            } else if block != nil { block!.append(line) } else { out.append(line) }
        }
        return (out + (block ?? [])).joined(separator: "\n")
    }

    /// Hides what looks like a credential: this pane sits on a second screen. A guard, not a guarantee.
    public static func mask(_ text: String) -> String {
        var t = replace(text, "\\b(sk-[A-Za-z0-9_-]{8}|gh[pousr]_[A-Za-z0-9]{4}|github_pat_[A-Za-z0-9]{4}|xox[abprs]-[A-Za-z0-9]{4}|AKIA[A-Z0-9]{4}|cmux_pat_[A-Za-z0-9]{2})[A-Za-z0-9_-]+", "$1…hidden")
        t = replace(t, "\\beyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]*", "eyJ…hidden")
        t = replace(t, "(?i)\\b(Bearer|Basic)\\s+[A-Za-z0-9._~+/=-]{12,}", "$1 …hidden")
        t = replace(t, "(?i)((?:password|passwd|secret|token|api[_-]?key)[A-Za-z0-9_-]{0,20}[\"']?\\s{0,3}[=:]\\s{0,3}[\"']?)(?!…)[^\\s\"'&,;]{8,}", "$1…hidden")
        return replace(t, "-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)", "…private key hidden")
    }

    public struct Call: Equatable, Sendable {
        public var id: String, at: Date, command: String, description: String
        public init(id: String, at: Date, command: String = "", description: String = "") { self.id = id; self.at = at; self.command = command; self.description = description }
    }

    /// The command that opened an output file: the closest one started just before the file appeared.
    public static func match(_ calls: [Call], born: Date, used: Set<String>) -> Call? {
        calls.filter { !used.contains($0.id) && $0.at <= born + 1.5 && born.timeIntervalSince($0.at) <= 15 }
            .min { abs(born.timeIntervalSince($0.at)) < abs(born.timeIntervalSince($1.at)) }
    }

    /// Files under the temp folder that a command sends its output to.
    public static func redirects(_ command: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "(?:>>?|\\btee\\s+(?:-a\\s+)?)\\s*[\"']?((?:/private)?/tmp/[A-Za-z0-9._/@+-]+\\.(?:log|out|txt|output))(?![A-Za-z0-9._/-])")
        let all = command as NSString
        var found: [String] = []
        for m in regex.matches(in: command, range: NSRange(location: 0, length: all.length)) {
            let path = all.substring(with: m.range(at: 1))
            if !found.contains(path) { found.append(path) }
        }
        return Array(found.prefix(6))
    }

    /// The exit code a finished background command leaves on its last line.
    public static func exitCode(_ text: String) -> Int? {
        guard let r = text.range(of: "\\[exited with code (-?\\d+)\\]\\s*$", options: .regularExpression) else { return nil }
        return Int(text[r].filter { $0.isNumber || $0 == "-" })
    }

    /// A tool's internal name as words: `mcp__cmux__cmux_exec` reads "Using cmux".
    public static func step(_ step: String) -> String {
        if step.hasPrefix("mcp__") {
            let server = step.dropFirst(5).components(separatedBy: "__").first ?? ""
            return "Using " + server.replacingOccurrences(of: "claude_ai_", with: "").replacingOccurrences(of: "_", with: " ")
        }
        return ["Bash": "Running a command", "Read": "Reading a file", "Edit": "Editing a file", "Write": "Writing a file", "Agent": "Running a subagent"][step] ?? step
    }

    public static func model(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "No model yet" }
        let name = replace(replace(id.components(separatedBy: "/").last!, "^claude-|:latest$", ""), "-(\\d+)-(\\d+)$", " $1.$2")
        return name.split(whereSeparator: { "- ".contains($0) }).map { $0 == "gpt" ? "GPT" : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    /// The tool an agent runs in, by the name people use.
    public static func harness(_ id: String) -> String {
        ["claude": "Claude", "claude-code": "Claude", "codex": "Codex", "opencode": "OpenCode", "open-code": "OpenCode", "cursor-agent": "Cursor", "cursor": "Cursor", "chief": "Chief", "cloud-v2": "Cloud", "gemini": "Gemini", "ollama": "Ollama", "openrouter": "OpenRouter", "copilot-cli": "Copilot", "github-copilot": "Copilot"][id] ?? id.capitalized
    }
    public static func compact(_ n: Int) -> String {
        func short(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
        return n >= 1_000_000 ? short((Double(n) / 1e5).rounded() / 10) + "M" : n >= 10_000 ? short((Double(n) / 1e2).rounded() / 10) + "K" : n.formatted(.number.locale(Locale(identifier: "en_US")))
    }
    public static func timer(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    public static func span(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        func two(_ a: Int, _ x: String, _ b: Int, _ y: String) -> String { b == 0 ? "\(a) \(x)" : "\(a) \(x) \(b) \(y)" }
        return m < 1 ? "under a minute" : m < 60 ? "\(m) min" : m <= 1440 ? two(m / 60, "h", m % 60, "min") : two(m / 1440, "d", m / 60 % 24, "h")
    }
    public static func ago(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : m < 1440 ? "\(m / 60) h ago" : "\(m / 1440) d ago"
    }
    public static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    /// Round axis steps: at most five gridlines.
    public static func tick(_ top: Double) -> Double {
        let power = pow(10, floor(log10(max(top, 1))))
        return [0.5, 1, 2.5, 5].map { $0 * power }.first { top / $0 <= 4 } ?? power * 5
    }
}
