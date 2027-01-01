// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import CmuxRemoteLayerKit
import InfoCore
import SwiftUI

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    if let i = arguments.firstIndex(of: "--page"), arguments.count > i + 1 { // the page a file would open in, for checking a viewer
        let path = arguments[i + 1], size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int ?? 0
        Task { print(await Viewer.page(for: MadeFile(id: path, kind: .data, size: size, at: Date(), chats: []))?.path ?? "none"); exit(0) }
        RunLoop.main.run()
    }
    // A picture of the view, for checking a build outside cmux (demo/picture.sh uses it):
    // --render FILE WIDTH HEIGHT [dark] [history] [scale=2] [select=WORD] [from=SECONDS to=SECONDS] [home=DIR temp=DIR] CMUX
    if let i = arguments.firstIndex(of: "--render"), arguments.count > i + 4 {
        render(to: arguments[i + 1], size: NSSize(width: Double(arguments[i + 2]) ?? 1600, height: Double(arguments[i + 3]) ?? 900), dark: arguments.contains("dark"), cmux: arguments.last!)
    }
    let model = Model()
    let helper = RemoteLayerHelper(name: "Info window", rootView: RootView(model: model))
    // cmux registers its own link scheme per build; its chat links are written with the plain one.
    let nightly = ProcessInfo.processInfo.environment["CMUX_BUNDLE_ID"]?.contains("nightly") ?? false
    model.open = { url in
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if parts?.scheme == "cmux", nightly { parts?.scheme = "cmux-nightly" }
        helper.open(parts?.url ?? url)
    }
    let source: Model.Source = { arguments in
        do { return try await helper.cmux.run(arguments) } catch let error as CmuxError {
            if arguments.first == "acp", error.code != "unavailable" { throw SourceRefused() }
            throw NSError(domain: "cmux", code: 1, userInfo: [NSLocalizedDescriptionKey: error.message])
        }
    }
    model.copy = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) }
    model.keepsSamples = true
    model.isPreview = { helper.cmux.blocked == "preview" }
    model.mayAct = { if helper.cmux.access >= .control { return true }; return await helper.cmux.requestAccess(.control) >= .control }
    var connected = false
    @MainActor func update() {
        guard connected else { return model.stop() }
        model.start(source)
    }
    helper.onConnection = { connected = $0; update() }
    helper.cmux.onAccess = { _ in update() }
    helper.run()
}

@MainActor func render(to path: String, size: NSSize, dark: Bool, cmux: String) -> Never {
    func option(_ name: String) -> String? { CommandLine.arguments.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } }
    Here.home = option("home") ?? Here.home
    let model = Model(home: option("home") ?? NSHomeDirectory(), temp: option("temp") ?? "/private/tmp")
    let app = NSApplication.shared, started = ProcessInfo.processInfo.systemUptime
    app.setActivationPolicy(.prohibited)
    app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let view = NSHostingView(rootView: RootView(model: model).background(dark ? hex(0x0b0b0b) : hex(0xf9f9f9)))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    model.start { arguments in
        guard let out = await Model.output(cmux, arguments) else { throw SourceRefused() }
        return out
    }
    if let gh = option("gh") { model.gh = gh }
    if CommandLine.arguments.contains("tell") { model.tells = true } else { model.tells = false }
    if CommandLine.arguments.contains("motion") { model.page = .motion }
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
        if let from = option("from").flatMap(Double.init) { model.show(option("to").flatMap(Double.init).map { .fixed(Date() - from, Date() - $0) } ?? .live(from)) }
        if CommandLine.arguments.contains("max") { model.show(.live(model.longest)) }
        if let word = option("place"), let p = model.places.first(where: { $0.name.contains(word) }) { model.select(.place(p.id)) }
        if let word = option("select") {
            if let a = model.agents.first(where: { $0.title.contains(word) }) { model.select(.agent(a.id)) }
            else if let (a, s) = model.agents.lazy.compactMap({ a in a.subs.first { $0.title.contains(word) }.map { (a, $0) } }).first { model.select(.sub(s.id, chat: a.id)) }
            else if let c = model.history.first(where: { $0.title.contains(word) }) { model.select(.past(c.id)) }
        }
    }
    // frames=N writes N numbered pictures, 15 a second, for a moving one.
    if let frames = option("frames").flatMap(Int.init) {
        var n = 0
        Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { timer in MainActor.assumeIsolated {
            let wait = option("wait").flatMap(Double.init) ?? 13
            guard ProcessInfo.processInfo.systemUptime - started > wait else { return }
            picture(view, size, String(path.dropLast(4)) + String(format: "-%03d.png", n)); n += 1
            if n >= frames { timer.invalidate(); exit(0) }
        } }
        app.run()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + (option("wait").flatMap(Double.init) ?? 15)) {
        picture(view, size, path)
        exit(0)
    }
    app.run()
    exit(1)
}
@MainActor func picture(_ view: NSView, _ size: NSSize, _ path: String) {
    view.layoutSubtreeIfNeeded()
    let scale = Int(CommandLine.arguments.first { $0.hasPrefix("scale=") }?.dropFirst(6) ?? "1") ?? 1
    let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    picture.size = size
    view.cacheDisplay(in: view.bounds, to: picture)
    try! picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
