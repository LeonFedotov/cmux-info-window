// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A file a session made: a render, a table, a model, a page.
public struct MadeFile: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case image, video, audio, model, drawing, table, data, document, page, code }
    public var id: String, kind: Kind, size: Int, at: Date, chats: Set<String>
    public init(id: String, kind: Kind, size: Int, at: Date, chats: Set<String>) { self.id = id; self.kind = kind; self.size = size; self.at = at; self.chats = chats }
    public var name: String { (id as NSString).lastPathComponent }
    public var folder: String { (id as NSString).deletingLastPathComponent }

    static let kinds: [String: Kind] = {
        var all: [String: Kind] = [:]
        for (kind, names) in [(Kind.image, "png jpg jpeg gif webp svg heic avif tiff tif bmp icns ico"), (.video, "mp4 mov webm m4v mkv"), (.audio, "mp3 wav m4a flac ogg aiff"), (.model, "stl 3mf obj step stp glb gltf usdz ply scad gcode"), (.drawing, "dxf dwg lbrn2 kicad_pcb"), (.table, "csv tsv xlsx"), (.data, "json jsonl ndjson bson geojson sqlite db yaml yml toml xml"), (.document, "pdf md docx pptx txt rtf log"), (.page, "html htm"), (.code, "swift py js mjs ts tsx jsx css sh c h cpp rs go rb ino cs java kt sql")] { for n in names.split(separator: " ") { all[String(n)] = kind } }
        return all
    }()
    public static func kind(_ path: String) -> Kind? { kinds[(path as NSString).pathExtension.lowercased()] }

    /// Paths named in a command or in what it printed. Whether they were made then is for the disk to say.
    static func paths(_ text: String, folder: String) -> [String] {
        let all = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: all.length)).compactMap { m in
            let word = all.substring(with: m.range(at: 1))
            guard kind(word) != nil, !word.contains("://"), !word.contains("*") else { return nil }
            let path = word.hasPrefix("~/") ? NSHomeDirectory() + word.dropFirst(1) : word.hasPrefix("/") ? word : folder.isEmpty ? "" : folder + "/" + word
            return path.isEmpty ? nil : (path as NSString).standardizingPath
        }
    }
    private static let regex = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_./~:-])((?:~/|/|\\./|\\.\\./)?[A-Za-z0-9_@%+=,./~-]*[A-Za-z0-9_-]\\.[A-Za-z0-9_]{1,9})(?![A-Za-z0-9_/-])")

    public static func made(_ entries: [Entry], chat: String, folder: String) -> [MadeFile] {
        var found: [String: MadeFile] = [:], looked: Set<String> = []
        for e in entries where e.kind == .tool {
            guard let at = e.at else { continue }
            let end = (e.end ?? at) + 90
            for path in (e.file.isEmpty ? [] : [e.file]) + paths(e.command, folder: folder) + paths(e.output, folder: folder) where found[path] == nil {
                guard kind(path) != nil, looked.count < 6000, looked.insert("\(path) \(Int(at.timeIntervalSince1970))").inserted else { continue }
                var st = stat()
                guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size > 0, !path.contains("/node_modules/"), !path.contains("/.git/"), !path.contains("/.build/") else { continue }
                let changed = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)), born = Date(timeIntervalSince1970: Double(st.st_birthtimespec.tv_sec))
                guard [changed, born].contains(where: { $0 >= at - 5 && $0 <= end }) || e.file == path else { continue }
                found[path] = MadeFile(id: path, kind: kind(path)!, size: Int(st.st_size), at: max(changed, born), chats: [chat])
            }
        }
        return Array(found.values)
    }
}

/// Where the sun stands, for a place and a moment (the Astronomical Almanac's short formula, good to a hundredth of a degree).
public enum Sun {
    public static func position(_ date: Date, latitude: Double, longitude: Double) -> (height: Double, heading: Double) {
        let r = Double.pi / 180, n = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545
        let l = (280.46 + 0.9856474 * n).truncatingRemainder(dividingBy: 360), g = (357.528 + 0.9856003 * n) * r
        let way = (l + 1.915 * sin(g) + 0.02 * sin(2 * g)) * r, tilt = (23.439 - 0.0000004 * n) * r
        let rise = atan2(cos(tilt) * sin(way), cos(way)) / r, fall = asin(sin(tilt) * sin(way))
        let turn = ((280.46061837 + 360.98564736629 * n + longitude - rise).truncatingRemainder(dividingBy: 360)) * r, lat = latitude * r
        let height = asin(sin(lat) * sin(fall) + cos(lat) * cos(fall) * cos(turn)), heading = atan2(-sin(turn), tan(fall) * cos(lat) - sin(lat) * cos(turn)) / r
        return (height / r, heading < 0 ? heading + 360 : heading)
    }
}
public struct Spot: Codable, Equatable, Sendable {
    public var name: String, latitude: Double, longitude: Double
    public init(name: String, latitude: Double, longitude: Double) { self.name = name; self.latitude = latitude; self.longitude = longitude }
    /// The city the Mac's time zone is named for. No permission, no network, and often a city or two off.
    public static func guess(_ zone: String = TimeZone.current.identifier, table: String? = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)) -> Spot? {
        for line in (table ?? "").split(separator: "\n") where !line.hasPrefix("#") {
            let part = line.split(separator: "\t").map(String.init)
            guard part.count > 2, part[2] == zone, let cut = part[1].dropFirst().firstIndex(where: { "+-".contains($0) }) else { continue }
            func degrees(_ s: Substring, _ whole: Int) -> Double { let d = s.dropFirst(), a = Double(d.prefix(whole)) ?? 0, b = Double(d.dropFirst(whole).prefix(2)) ?? 0, c = Double(d.dropFirst(whole + 2)) ?? 0; return (a + b / 60 + c / 3600) * (s.hasPrefix("-") ? -1 : 1) }
            return Spot(name: zone.components(separatedBy: "/").last!.replacingOccurrences(of: "_", with: " "), latitude: degrees(part[1][..<cut], 2), longitude: degrees(part[1][cut...], 3))
        }
        return nil
    }
}

/// Everything the top bar shows, said in words instead of drawn.
public enum Story {
    public struct Facts: Sendable {
        public var place: String?, sun: (height: Double, heading: Double)?, working: [String] = [], waiting: [String] = [], logs = 0, commands = 0, cpu: Double?, memory: String?, network: String?
        public init() {}
    }
    static func list(_ names: [String]) -> String { names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names.last! }
    public static func tell(now: Date, _ f: Facts, calendar: Calendar = .current) -> String {
        let h = calendar.component(.hour, from: now), m = calendar.component(.minute, from: now), twelve = h % 12 == 0 ? 12 : h % 12
        let part = h < 5 ? "at night" : h < 12 ? "in the morning" : h < 17 ? "in the afternoon" : h < 22 ? "in the evening" : "at night"
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US"); day.timeZone = calendar.timeZone; day.dateFormat = "EEEE, d MMMM yyyy"
        var out = ["It is \(twelve):\(String(format: "%02d", m)) \(part) on \(day.string(from: now))."]
        if let place = f.place { out.append("You are in \(place).") }
        if let sun = f.sun {
            let side = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Int((sun.heading / 45).rounded()) % 8], n = Int(abs(sun.height).rounded())
            out.append(sun.height > 0 ? "The sun is up, \(n) degrees above the horizon in the \(side), so it is \(sun.height > 25 ? "bright" : sun.height > 8 ? "light" : "barely light") outside." : sun.height > -6 ? "The sun is \(n) degrees below the horizon, so it is twilight." : "The sun is below the horizon, so it is dark outside.")
        }
        let some = f.working.prefix(3).map { "“\($0)”" }, rest = f.working.count - some.count
        out.append(f.working.isEmpty ? "No agents are working." : "\(f.working.count == 1 ? "One agent is" : "\(f.working.count) agents are") working, on \(list(some + (rest > 0 ? ["\(rest) more"] : []))).")
        if let first = f.waiting.first { out.append(f.waiting.count == 1 ? "“\(first)” is waiting for you." : "\(f.waiting.count) are waiting for you, “\(first)” first.") } else { out.append("Nothing is waiting for you.") }
        if f.commands > 0 { out.append("They ran \(f.commands.formatted(.number.locale(Locale(identifier: "en_US")))) commands in this period, and \(f.logs == 0 ? "none is" : f.logs == 1 ? "one is" : "\(f.logs) are") running now.") }
        let parts = [f.cpu.map { "the processor is \(Int($0.rounded()))% busy" }, f.memory.map { "\($0) of memory is in use" }, f.network.map { "\($0) a second is moving over the network" }].compactMap { $0 }
        if !parts.isEmpty { let t = list(parts); out.append(t.prefix(1).uppercased() + t.dropFirst() + ".") }
        return out.joined(separator: " ")
    }
}
public extension Rules {
    static func bytes(_ n: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]; var v = max(0, n), i = 0
        while v >= 1000, i < units.count - 1 { v /= 1024; i += 1 }
        return (v < 10 && i > 0 ? String(format: "%.1f", v) : String(Int(v.rounded()))) + " " + units[i]
    }
}
