// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import InfoCore
import SwiftUI

enum Here {
    /// The demo has a home of its own, so its pictures never show where anyone is.
    nonisolated(unsafe) static var home = NSHomeDirectory()
    static let spot: Spot? = {
        let path = home + "/Library/Application Support/InfoWindow/place.json" // {"name": "Athens", "latitude": 37.98, "longitude": 23.73}
        return FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Spot.self, from: $0) } ?? Spot.guess()
    }()
    static func sun(_ now: Date) -> (height: Double, heading: Double)? { spot.map { Sun.position(now, latitude: $0.latitude, longitude: $0.longitude) } }
}
extension View {
    /// The sky outside, behind this, with words that stay readable whatever the hour.
    func sky(_ model: Model, _ look: Look) -> some View {
        let sun = Here.sun(model.now), bright = (sun?.height ?? 20) > 4
        return foregroundStyle(bright ? Color.black.opacity(0.85) : .white).shadow(color: bright ? .white.opacity(0.6) : .black.opacity(0.6), radius: 3)
            .background { Sky(height: sun?.height ?? 20, heading: sun?.heading ?? 180) }.clipShape(RoundedRectangle(cornerRadius: look.u * 0.8)).overlay(RoundedRectangle(cornerRadius: look.u * 0.8).strokeBorder(look.edge))
            .hint(model) { _ in sun.map { "The sun is \(Int(abs($0.height).rounded()))° \($0.height >= 0 ? "above" : "below") the horizon in \(Here.spot!.name)" } }
    }
}
/// The top bar in words.
struct StoryHeader: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    var facts: Story.Facts {
        var f = Story.Facts()
        f.place = Here.spot?.name; f.sun = Here.sun(model.now); f.working = model.working.map(\.title); f.waiting = model.waiting.map(\.title); f.logs = model.running.count; f.commands = model.commandCount
        f.cpu = model.samples.last?.cpu; f.memory = model.ram.used > 0 ? "\(Rules.bytes(model.ram.used)) of \(Rules.bytes(model.ram.all))" : nil; f.network = model.net.last.map { Rules.bytes($0.down + $0.up) }
        return f
    }
    var body: some View {
        Text(Story.tell(now: model.now, facts)).font(.system(size: look.u * 1.15, weight: .medium, design: .serif)).lineSpacing(look.u * 0.15).lineLimit(4).minimumScaleFactor(0.6)
            .padding(.horizontal, look.u * 1.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).sky(model, look)
    }
}
/// East is left, west is right, and the sun is where it is.
struct Sky: View {
    let height: Double, heading: Double
    static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ k: Double) -> Color { let k = min(1, max(0, k)); return Color(red: a.0 + (b.0 - a.0) * k, green: a.1 + (b.1 - a.1) * k, blue: a.2 + (b.2 - a.2) * k) }
    var body: some View {
        let day = (height + 6) / 26, glow = max(0, 1 - abs(height - 1) / 11)
        Canvas { c, size in
            let top = Self.mix((0.02, 0.03, 0.10), (0.38, 0.66, 0.93), day), low = Self.mix((0.06, 0.08, 0.18), (0.80, 0.91, 0.98), day)
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [top, low]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            if glow > 0 { c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [.orange.opacity(0), Color(red: 1, green: 0.55, blue: 0.3).opacity(0.75 * glow)]), startPoint: CGPoint(x: 0, y: size.height * 0.25), endPoint: CGPoint(x: 0, y: size.height))) }
            if height < -3 { for i in 0..<60 { let x = abs((sin(Double(i) * 12.99) * 43758.5).truncatingRemainder(dividingBy: 1)), y = abs((sin(Double(i) * 78.2) * 12543.1).truncatingRemainder(dividingBy: 1)); c.fill(Path(ellipseIn: CGRect(x: x * size.width, y: y * size.height * 0.85, width: 1.6, height: 1.6)), with: .color(.white.opacity(min(0.8, (-height - 3) / 15) * (0.4 + 0.6 * y)))) } }
            let x = size.width * CGFloat(min(0.97, max(0.03, (heading - 60) / 240))), y = size.height * CGFloat(1 - min(0.84, max(-0.3, height / 70))), r = size.height * 0.17
            if height > -4 {
                c.fill(Path(ellipseIn: CGRect(x: x - r * 4, y: y - r * 4, width: r * 8, height: r * 8)), with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.7).opacity(0.75), .clear]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r * 4))
                c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 1, green: 0.93 - 0.25 * glow, blue: 0.65 - 0.35 * glow)))
            }
        }.accessibilityHidden(true)
    }
}
