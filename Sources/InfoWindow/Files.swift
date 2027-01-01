// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import InfoCore
import SwiftUI

extension MadeFile.Kind {
    var icon: String { switch self { case .image: "photo"; case .video: "film"; case .audio: "waveform"; case .model: "cube"; case .drawing: "ruler"; case .table: "tablecells"; case .data: "curlybraces"; case .document: "doc.text"; case .page: "globe"; case .code: "chevron.left.forwardslash.chevron.right" } }
    var title: String { switch self { case .image: "Pictures"; case .video: "Video"; case .audio: "Sound"; case .model: "3D models"; case .drawing: "Drawings"; case .table: "Tables"; case .data: "Data"; case .document: "Documents"; case .page: "Pages"; case .code: "Code" } }
}
/// What sessions made. Hover for a quick look; click to open it in the pane on the right.
struct FilesCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    var body: some View {
        let list = model.madeShown, kinds = Set(model.made.map(\.kind))
        Card {
            HStack { Heading(text: "Files made"); Text(list.count.formatted()).font(look.font(0.85)).foregroundStyle(look.ink2); Spacer(minLength: 4); ScopeLine(model: model) }
            Picker("Kind", selection: $model.madeKind) { Text("All but code").tag(MadeFile.Kind?.none); ForEach(MadeFile.Kind.allCases.filter(kinds.contains), id: \.self) { Text($0.title).tag(MadeFile.Kind?.some($0)) } }.labelsHidden().pickerStyle(.menu).fixedSize()
            ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list.prefix(300)) { f in
                    RowButton(chosen: false) { model.preview(f) } content: {
                        HStack(spacing: look.u * 0.6) {
                            Image(systemName: f.kind.icon).foregroundStyle(look.accent).frame(width: look.u * 1.4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.name).lineLimit(1).truncationMode(.middle)
                                Text("\(Rules.bytes(Double(f.size))), \(Rules.ago(model.now.timeIntervalSince(f.at)))\(f.chats.first.flatMap(model.title).map { ", \($0)" } ?? "")").font(look.font(0.82)).foregroundStyle(look.ink2).lineLimit(1)
                            }
                        }
                    }
                    .onContinuousHover(coordinateSpace: .named("root")) { if case let .active(p) = $0 { model.peek = (f, p) } else if model.peek?.file == f { model.peek = nil } }
                    .contextMenu {
                        Button("Open beside") { model.preview(f) }
                        Button("Open in Sublime Text") { Self.open(f.id, in: ["com.sublimetext.4", "com.sublimetext.3"]) }
                        Button("Open with its own app") { NSWorkspace.shared.open(URL(fileURLWithPath: f.id)) }
                        Divider()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.id)]) }
                        Button("Open its folder in cmux") { Self.open(f.folder, in: ["com.cmuxterm.app.nightly", "com.cmuxterm.app"]) }
                        Button("Save a copy to Downloads") { Self.save(f) }
                        Button("Copy path") { model.copy(f.id) }
                    }
                }
                if list.isEmpty { Text(model.past.isEmpty ? "Reading your history" : "No files in this period.").foregroundStyle(look.ink2) }
            }.padding(.trailing, look.u * 0.4) }
        }
    }
    static func open(_ path: String, in apps: [String]) {
        guard let app = apps.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first else { NSWorkspace.shared.open(URL(fileURLWithPath: path)); return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    static func save(_ f: MadeFile) {
        guard let to = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let base = (f.name as NSString).deletingPathExtension, ext = (f.name as NSString).pathExtension
        var goal = to.appendingPathComponent(f.name), n = 2
        while FileManager.default.fileExists(atPath: goal.path) { goal = to.appendingPathComponent("\(base) \(n).\(ext)"); n += 1 }
        try? FileManager.default.copyItem(at: URL(fileURLWithPath: f.id), to: goal)
    }
}
/// A quick look beside the pointer, for what can be shown at a glance.
struct PeekView: View {
    @Environment(\.look) var look
    let file: MadeFile, at: CGPoint, room: CGSize
    @State private var image: NSImage?
    @State private var words: String?
    var body: some View {
        let w = look.u * 24, h = look.u * 18, x = at.x + 18 + w < room.width ? at.x + 18 : at.x - w - 18
        VStack(alignment: .leading, spacing: look.u * 0.4) {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if let words { Text(words).font(.system(size: look.u * 0.75, design: .monospaced)).lineLimit(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
            else { Image(systemName: file.kind.icon).font(look.font(4)).foregroundStyle(look.ink2).frame(maxWidth: .infinity, maxHeight: .infinity) }
            Text(file.name).font(look.font(0.85, .medium)).lineLimit(1).truncationMode(.middle)
        }
        .padding(look.u * 0.8).frame(width: w, height: h).background(look.surface, in: RoundedRectangle(cornerRadius: look.u * 0.7)).overlay(RoundedRectangle(cornerRadius: look.u * 0.7).strokeBorder(look.edge)).shadow(color: .black.opacity(0.45), radius: look.u, y: look.u * 0.4)
        .offset(x: max(6, x), y: max(6, min(at.y - h / 3, room.height - h - 6))).allowsHitTesting(false)
        .task(id: file.id) {
            image = nil; words = nil
            let path = file.id, kind = file.kind, size = file.size
            let got = await Task.detached { () -> (NSImage?, String?) in
                if kind == .image, size < 60_000_000 { return (NSImage(contentsOfFile: path), nil) }
                if [.table, .data, .document, .page, .code].contains(kind), !["bson", "sqlite", "db", "xlsx", "docx", "pptx", "pdf"].contains((path as NSString).pathExtension.lowercased()), let f = FileHandle(forReadingAtPath: path) { return (nil, Rules.mask(String(decoding: (try? f.read(upToCount: 2500)) ?? Data(), as: UTF8.self))) }
                return (nil, nil)
            }.value
            if !Task.isCancelled { image = got.0; words = got.1 }
        }
    }
}
/// Files cmux has no viewer for open in a page of their own, made from open-source viewers.
enum Viewer {
    static let kinds = ["csv": "table", "tsv": "table", "json": "data", "jsonl": "data", "ndjson": "data", "geojson": "data", "bson": "data", "stl": "model", "3mf": "model", "dxf": "drawing"]
    static func page(for file: MadeFile) async -> URL? {
        guard let kind = kinds[(file.name as NSString).pathExtension.lowercased()], file.size < 80_000_000, let code = Bundle.main.url(forResource: kind, withExtension: "js", subdirectory: "viewers") else { return nil }
        return await Task.detached { () -> URL? in
            guard let data = FileManager.default.contents(atPath: file.id), let script = try? String(contentsOf: code, encoding: .utf8) else { return nil }
            let title = file.name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            // The page holds the file itself and may load nothing else: what is in a file cannot reach out.
            let html = """
            <!doctype html><html><head><meta charset="utf-8"><title>\(title)</title>
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src blob:">
            <style>html,body,#view{height:100%;margin:0}body{font:14px system-ui;color-scheme:light dark;background:Canvas;color:CanvasText}.note{position:fixed;left:12px;bottom:8px;margin:0;opacity:.7}canvas{display:block}</style></head>
            <body><div id="view"></div><script type="text/plain" id="file">\(data.base64EncodedString())</script>
            <script>\(script.replacingOccurrences(of: "</script", with: "<\\/script"))</script></body></html>
            """
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("InfoWindow-\(UUID().uuidString)")
            let page = folder.appendingPathComponent("\(file.name).html")
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); try html.write(to: page, atomically: true, encoding: .utf8); return page } catch { return nil }
        }.value
    }
}
