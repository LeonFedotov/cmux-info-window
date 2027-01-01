// SPDX-License-Identifier: GPL-3.0-or-later
import InfoCore
import SwiftUI

// MARK: - Limits, pull requests

struct SideCard: View {
    @ObservedObject var model: Model
    @Environment(\.look) var look
    var pulls: [(label: String, url: URL)] {
        var seen: Set<String> = []
        return model.agents.flatMap(\.pulls).compactMap { s in
            guard seen.insert(s).inserted, let url = URL(string: s), url.scheme == "https", url.host() == "github.com", url.pathComponents.count == 5, url.pathComponents[3] == "pull" else { return nil }
            return ("\(url.pathComponents[2]) #\(url.pathComponents[4])", url)
        }
    }
    var body: some View {
        Card { ScrollView { VStack(alignment: .leading, spacing: look.u * 0.8) {
            Heading(text: "Usage limits")
            ForEach(model.limits) { l in
                VStack(alignment: .leading, spacing: look.u * 0.25) {
                    HStack { Text(l.label).lineLimit(1); Spacer(); Text("\(Int(l.used.rounded()))%").fontWeight(.semibold).monospacedDigit() }
                    Meter(share: l.used / 100)
                    if let r = l.resets { Text("Resets in \(Rules.span(r.timeIntervalSince(model.now)))").font(look.font(0.85)).foregroundStyle(look.ink2) }
                }
            }
            if model.limits.isEmpty { Text("None reported.").foregroundStyle(look.ink2) }
            Heading(text: "Pull requests").padding(.top, look.u * 0.4)
            ForEach(pulls.prefix(8), id: \.url) { p in Button { model.open(p.url) } label: { Text(p.label).lineLimit(1).underline() }.buttonStyle(.plain) }
            if pulls.isEmpty { Text("None from recent chats.").foregroundStyle(look.ink2) }
        } } }
    }
}

