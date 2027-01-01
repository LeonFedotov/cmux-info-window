// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The period everything on the pane shows: a length that slides along with now, or a fixed piece of the past.
public enum Period: Equatable, Sendable {
    case live(TimeInterval), fixed(Date, Date)
    public func window(_ now: Date) -> (from: Date, to: Date) {
        switch self { case let .live(length): (now - length, now); case let .fixed(from, to): (from, to) }
    }
    public var isLive: Bool { if case .live = self { true } else { false } }
    public var length: TimeInterval { switch self { case let .live(l): l; case let .fixed(a, b): b.timeIntervalSince(a) } }

    /// The period a drag picks. One that reaches the right edge of a view ending now stays live.
    public static func picked(_ a: Date, _ b: Date, in view: (from: Date, to: Date), now: Date) -> Period {
        let reach = view.to.timeIntervalSince(view.from) * 0.015
        let low = max(min(a, b), view.from), high = min(max(a, b), view.to), length = max(60, high.timeIntervalSince(low))
        return high >= now - max(reach, 1) ? .live(max(60, now.timeIntervalSince(low))) : .fixed(low, low + length)
    }
}
public enum Scale {
    static let steps: [TimeInterval] = [60, 300, 900, 1800, 3600, 10_800, 21_600, 43_200, 86_400, 172_800, 604_800, 1_209_600]
    /// Even steps for an axis or for columns, whatever the length of the period.
    public static func step(_ length: TimeInterval, most: Int) -> TimeInterval {
        steps.first { length / $0 <= Double(most) } ?? 2_592_000
    }
    /// The first step at or after a date, on local clock hours and days.
    public static func start(_ date: Date, _ step: TimeInterval) -> Date {
        let shift = Double(TimeZone.current.secondsFromGMT(for: date)), t = date.timeIntervalSince1970 + shift
        return Date(timeIntervalSince1970: ceil(t / step) * step - shift)
    }
    public static func name(_ step: TimeInterval) -> String {
        step < 3600 ? "\(Int(step / 60)) min" : step == 3600 ? "hour" : step < 86400 ? "\(Int(step / 3600)) hours" : step == 86400 ? "day" : "\(Int(step / 86400)) days"
    }
}

public struct Bar: Equatable, Sendable { public var chat: String, from: Date, to: Date, family: Family, tokens: Int }
public struct Column: Equatable, Sendable { public var start: Date, tokens: [Family: Int]; public var total: Int { tokens.values.reduce(0, +) } }
/// What the graphs show for one period.
public struct Digest: Equatable, Sendable {
    public var bars: [String: [Bar]] = [:], minutes: [String: Int] = [:], columns: [Column] = [], step: TimeInterval = 3600
    public var strip: [Int] = [], stripFrom = Date.distantPast, stripTo = Date.distantPast, earliest: Date?
    public init() {}
}

/// Which chats worked in which minute, and the tokens they wrote, read from the tools' own records.
public actor ActivityIndex {
    public struct Source: Sendable, Equatable { public var chat: String, path: String, codex: Bool; public init(chat: String, path: String, codex: Bool) { self.chat = chat; self.path = path; self.codex = codex } }
    typealias Minutes = [Int32: [Family: Int]]
    var chats: [String: Minutes] = [:], ledger: [String: Minutes] = [:], offsets: [String: UInt64] = [:], messages: Set<Int> = [], codexModel: [String: Family] = [:]
    public init() {}

    /// Reads what was added since last time. Returns whether anything was.
    public func read(_ sources: [Source]) -> Bool {
        var changed = false
        for s in sources {
            if Task.isCancelled { break }
            var paths = [s.path]
            if !s.codex { let folder = (s.path as NSString).deletingPathExtension + "/subagents"; paths += ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".jsonl") }.map { "\(folder)/\($0)" } }
            for path in paths { if add(path, s) { changed = true } }
        }
        return changed
    }
    /// Turns of harnesses whose records are not read here, from cmux's ledger.
    public func set(ledger turns: [Turn]) {
        ledger = [:]
        for t in turns {
            let end = Int32((t.end ?? Date()).timeIntervalSince1970 / 60), start = min(end, Int32(t.start.timeIntervalSince1970 / 60))
            for m in start...end { ledger[t.id, default: [:]][m, default: [:]][t.family, default: 0] += m == end ? t.tokens : 0 }
        }
    }

    func add(_ path: String, _ s: Source) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        var at = offsets[path] ?? 0, changed = false
        if size < at { at = 0 }
        guard size > at, (try? file.seek(toOffset: at)) != nil else { return false }
        var rest = Data()
        while let chunk = try? file.read(upToCount: 8 << 20), !chunk.isEmpty {
            rest.append(chunk)
            guard let end = rest.lastIndex(of: 10) else { continue }
            let whole = rest[rest.startIndex...end]
            whole.withUnsafeBytes { bytes in Bytes.lines(bytes) { line in if note(line, s) { changed = true } } }
            at += UInt64(whole.count)
            rest = Data(rest[(end + 1)...])
        }
        offsets[path] = at // a line still being written is read next time
        return changed
    }
    func note(_ line: UnsafeRawBufferPointer, _ s: Source) -> Bool {
        var family = Family.other, tokens = 0
        if s.codex {
            if Bytes.find(line, "\"type\":\"turn_context\"") != nil { codexModel[s.chat] = Family(model: Bytes.string(line, after: "\"model\":\"")); return false }
            guard Bytes.find(line, "\"type\":\"response_item\"") != nil || Bytes.find(line, "\"type\":\"token_count\"") != nil else { return false }
            family = codexModel[s.chat] ?? .gpt
            if let last = Bytes.find(line, "\"last_token_usage\"") { tokens = Bytes.int(UnsafeRawBufferPointer(rebasing: line[last...]), after: "\"output_tokens\":") ?? 0 }
        } else {
            guard Bytes.find(line, "\"type\":\"assistant\"") != nil, let model = Bytes.string(line, after: "\"model\":\""), model != "<synthetic>" else { return false }
            family = Family(model: model)
            // One message is written once per part, and a forked chat repeats its parent's: count it once.
            if let id = Bytes.string(line, after: "\"id\":\"msg_"), !messages.insert(id.hashValue).inserted { return false }
            tokens = Bytes.int(line, after: "\"output_tokens\":") ?? 0
        }
        guard let time = Bytes.string(line, after: "\"timestamp\":\"").flatMap(Bytes.seconds) else { return false }
        chats[s.chat, default: [:]][Int32(time / 60), default: [:]][family, default: 0] += tokens
        return true
    }

    /// `only` limits the graphs to some chats; the minutes are always everyone's, for the list of who was active.
    public func digest(from: Date, to: Date, columns most: Int, stripFrom: Date, stripTo: Date, stripCount: Int, only: Set<String>? = nil) -> Digest {
        var d = Digest()
        d.step = Scale.step(to.timeIntervalSince(from), most: most)
        let low = Int32(from.timeIntervalSince1970 / 60), high = Int32(to.timeIntervalSince1970 / 60), first = Scale.start(from, d.step) - d.step
        let count = max(1, Int(ceil(to.timeIntervalSince(first) / d.step)))
        var columns = (0..<count).map { Column(start: first + Double($0) * d.step, tokens: [:]) }
        let stripStep = max(60, stripTo.timeIntervalSince(stripFrom) / Double(max(1, stripCount)))
        var active = [Set<String>](repeating: [], count: max(1, stripCount)), earliest = Int32.max
        for (chat, minutes) in chats.merging(ledger, uniquingKeysWith: { a, _ in a }) {
            var inside: [Int32] = []
            let counts = only?.contains(chat) ?? true
            for (m, families) in minutes {
                earliest = min(earliest, m)
                let date = Date(timeIntervalSince1970: Double(m) * 60), slot = Int(date.timeIntervalSince(stripFrom) / stripStep)
                if counts, active.indices.contains(slot), date >= stripFrom { active[slot].insert(chat) }
                guard m >= low, m <= high else { continue }
                inside.append(m)
                let i = Int(date.timeIntervalSince(first) / d.step)
                if counts, columns.indices.contains(i) { for (f, n) in families where n > 0 { columns[i].tokens[f, default: 0] += n } }
            }
            guard !inside.isEmpty else { continue }
            d.minutes[chat] = inside.count
            guard counts else { continue }
            inside.sort()
            var bars: [Bar] = [], start = inside[0], end = inside[0], sums: [Family: Int] = [:]
            func close() {
                let best = Family.allCases.max { (sums[$0] ?? -1) < (sums[$1] ?? -1) } ?? .other
                bars.append(Bar(chat: chat, from: max(from, Date(timeIntervalSince1970: Double(start) * 60)), to: min(to, Date(timeIntervalSince1970: Double(end + 1) * 60)), family: best, tokens: sums.values.reduce(0, +)))
            }
            for m in inside {
                if m - end > 5 { close(); start = m; sums = [:] } // a break of over five minutes ends a bar
                end = m
                for (f, n) in minutes[m]! { sums[f, default: 0] += n }
            }
            close()
            d.bars[chat] = bars
        }
        d.columns = columns; d.strip = active.map(\.count); d.stripFrom = stripFrom; d.stripTo = stripTo
        d.earliest = earliest == .max ? nil : Date(timeIntervalSince1970: Double(earliest) * 60)
        return d
    }
}

/// Finds fields in long lines without decoding them: the records are over a gigabyte.
enum Bytes {
    static func lines(_ bytes: UnsafeRawBufferPointer, _ each: (UnsafeRawBufferPointer) -> Void) {
        var at = 0
        while at < bytes.count, let hit = memchr(bytes.baseAddress! + at, 10, bytes.count - at) {
            let end = UnsafeRawPointer(hit) - bytes.baseAddress!
            if end > at { each(UnsafeRawBufferPointer(rebasing: bytes[at..<end])) }
            at = end + 1
        }
    }
    static func find(_ line: UnsafeRawBufferPointer, _ word: StaticString) -> Int? {
        guard let hit = memmem(line.baseAddress!, line.count, word.utf8Start, word.utf8CodeUnitCount) else { return nil }
        return UnsafeRawPointer(hit) - line.baseAddress!
    }
    static func string(_ line: UnsafeRawBufferPointer, after word: StaticString) -> String? {
        guard let at = find(line, word) else { return nil }
        let start = at + word.utf8CodeUnitCount, room = min(100, line.count - start)
        guard room > 0, let end = memchr(line.baseAddress! + start, 34, room) else { return nil }
        return String(decoding: line[start..<(UnsafeRawPointer(end) - line.baseAddress!)], as: UTF8.self)
    }
    static func int(_ line: UnsafeRawBufferPointer, after word: StaticString) -> Int? {
        guard let at = find(line, word) else { return nil }
        var i = at + word.utf8CodeUnitCount, n = 0, any = false
        while i < line.count, case let c = line[i], c >= 48, c <= 57 { n = n * 10 + Int(c - 48); any = true; i += 1 }
        return any ? n : nil
    }
    /// "2026-12-31T11:51:09.065Z" as seconds since 1970.
    static func seconds(_ s: String) -> Double? {
        let u = Array(s.utf8)
        guard u.count >= 20, u.last == 90 else { return nil }
        func n(_ a: Int, _ b: Int) -> Int { u[a..<b].reduce(0) { $0 * 10 + Int($1) - 48 } }
        var y = n(0, 4); let m = n(5, 7), day = n(8, 10)
        guard (1...12).contains(m), (1...31).contains(day) else { return nil }
        y -= m <= 2 ? 1 : 0
        let era = y / 400, yoe = y - era * 400, doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + day - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return Double((era * 146_097 + doe - 719_468) * 86400 + n(11, 13) * 3600 + n(14, 16) * 60 + n(17, 19))
    }
}

/// A command from the past, rebuilt from a chat's record: its own log file is long gone.
public struct PastCommand: Equatable, Sendable { public var stream: LogStream, output: String }
extension Transcript {
    /// The lines of a record written in a period, newest `most` bytes.
    static func slice(_ path: String, from: Date, to: Date, most: Int = 64 << 20, only: ((UnsafeRawBufferPointer) -> Bool)? = nil) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { return [] }
        let low = from.timeIntervalSince1970, high = to.timeIntervalSince1970
        var found: [Range<Int>] = []
        return data.withUnsafeBytes { bytes in
            Bytes.lines(bytes) { line in
                guard line.count < 8 << 20, only?(line) ?? true, let t = Bytes.string(line, after: "\"timestamp\":\"").flatMap(Bytes.seconds), t >= low, t <= high else { return }
                let start = line.baseAddress! - bytes.baseAddress!
                found.append(start..<(start + line.count))
            }
            var size = 0, first = found.count
            while first > 0, size + found[first - 1].count <= most { first -= 1; size += found[first].count }
            return found[first...].compactMap { range in autoreleasepool { try? JSONSerialization.jsonObject(with: Data(bytes[range])) as? [String: Any] } }
        }
    }
    public static func entries(_ path: String, codex: Bool, from: Date, to: Date) -> [Entry] {
        let rows = slice(path, from: from, to: to)
        return codex ? self.codex(rows) : claude(rows)
    }
    /// Everything a chat and its subagents did in a period, read once for the logs, the marks and the tools.
    public static func all(_ path: String, codex: Bool, from: Date, to: Date, most: Int = 64 << 20) -> [Entry] {
        // These are kept for the whole period, so each keeps only what the lists show of it.
        func light(_ list: [Entry]) -> [Entry] { list.map { e in var e = e; e.text = String(e.text.prefix(200)); e.command = String(e.command.prefix(1500)); e.output = String(e.output.suffix(6000)); return e } }
        if codex { return autoreleasepool { light(self.codex(slice(path, from: from, to: to, most: most), all: true)) } }
        return ([path] + subagents(path, since: from)).flatMap { name in autoreleasepool { light(claude(slice(name, from: from, to: to, most: most), all: true)) } }
    }
    public static func commands(_ path: String, chat: String, codex: Bool, from: Date, to: Date) -> [PastCommand] {
        let entries = codex ? self.codex(slice(path, from: from, to: to), all: true) : ([path] + subagents(path, since: from)).flatMap { claude(slice($0, from: from, to: to) { Bytes.find($0, "\"tool_use\"") != nil || Bytes.find($0, "\"tool_result\"") != nil }, all: true) }
        return entries.compactMap { e in
            guard e.kind == .tool, !e.command.isEmpty, e.at != nil else { return nil }
            return PastCommand(stream: LogStream(entry: e, chat: chat, path: path), output: e.output)
        }
    }
    /// The records of the subagents a Claude chat started, written to since a date.
    static func subagents(_ chat: String, since: Date) -> [String] {
        let folder = (chat as NSString).deletingPathExtension + "/subagents"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".jsonl") }.map { "\(folder)/\($0)" }
            .filter { ((try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date ?? .distantPast) >= since }
    }
    /// Codex's record of a chat, by the id at the end of its name.
    public static func codexPath(_ session: String, homes: [String]) -> String? {
        for home in homes {
            guard let all = FileManager.default.enumerator(atPath: home + "/sessions") else { continue }
            for case let name as String in all where name.hasSuffix("\(session).jsonl") { return "\(home)/sessions/\(name)" }
        }
        return nil
    }
}

/// Processor, memory and log rate over time. Nothing else on the Mac keeps these, so the pane does.
public struct Sample: Equatable, Sendable { public var at: Date, cpu: Double, memory: Double, lines: Double; public init(at: Date, cpu: Double, memory: Double, lines: Double) { self.at = at; self.cpu = cpu; self.memory = memory; self.lines = lines } }
public actor SampleStore {
    let path: String, days = 30.0
    public init(_ path: String) { self.path = path }
    public func load() -> [Sample] {
        let old = Date() - days * 86400, text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let all = text.split(separator: "\n").compactMap { line -> Sample? in
            let v = line.split(separator: ",").compactMap { Double($0) }
            return v.count == 4 ? Sample(at: Date(timeIntervalSince1970: v[0]), cpu: v[1], memory: v[2], lines: v[3]) : nil
        }
        let kept = all.filter { $0.at > old }
        if kept.count < all.count * 9 / 10 { try? (kept.map(Self.line).joined()).write(toFile: path, atomically: true, encoding: .utf8) }
        return kept
    }
    static func line(_ s: Sample) -> String { "\(Int(s.at.timeIntervalSince1970)),\(Int(s.cpu.rounded())),\(Int(s.memory.rounded())),\(Int(s.lines))\n" }
    public func add(_ s: Sample) {
        if !FileManager.default.fileExists(atPath: path) { try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true); FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        defer { try? file.close() }
        _ = try? file.seekToEnd(); try? file.write(contentsOf: Data(Self.line(s).utf8))
    }
    /// At most `count` averaged points across a period; nil where nothing was recorded.
    public static func line(_ samples: [Sample], from: Date, to: Date, count: Int, _ value: (Sample) -> Double) -> [Double?] {
        var sums = [(Double, Int)](repeating: (0, 0), count: count)
        let step = max(1, to.timeIntervalSince(from)) / Double(count)
        for s in samples where s.at >= from && s.at <= to { let i = min(count - 1, Int(s.at.timeIntervalSince(from) / step)); sums[i].0 += value(s); sums[i].1 += 1 }
        return sums.map { $0.1 > 0 ? $0.0 / Double($0.1) : nil }
    }
}
