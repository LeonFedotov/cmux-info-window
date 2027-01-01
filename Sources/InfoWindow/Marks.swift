// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import InfoCore
import SwiftUI

/// A badge for the maker of a model, or for the tool an agent runs in: a letter on a quiet tile.
/// The makers' own logos are their trademarks and are not shipped. To use logos you have the right to,
/// put SVG files named by id (claude.svg, openai.svg, ollama.svg) in
/// ~/Library/Application Support/InfoWindow/marks; openai-dark.svg is used instead on a dark background.
enum Mark {
    static let makers = [("claude", "claude"), ("opus", "claude"), ("sonnet", "claude"), ("haiku", "claude"), ("fable", "claude"), ("mythos", "claude"), ("gpt", "openai"), ("codex", "openai"), ("gemini", "gemini"), ("gemma", "gemini"), ("deepseek", "deepseek"), ("qwen", "qwen"), ("mistral", "mistral"), ("mixtral", "mistral"), ("devstral", "mistral"), ("llama", "meta"), ("grok", "grok"), ("kimi", "kimi"), ("glm", "zai"), ("minimax", "minimax"), ("nemotron", "nvidia")]
    static let names = ["claude": "Claude", "openai": "OpenAI", "zai": "Z.ai", "meta": "Meta", "nvidia": "NVIDIA", "deepseek": "DeepSeek", "minimax": "MiniMax", "opencode": "OpenCode", "openrouter": "OpenRouter"]
    static func name(_ id: String) -> String { names[id] ?? id.capitalized }

    /// The maker of the model when it is known, else the tool the agent runs in.
    static func id(model: String?, harness: String) -> String {
        // "ollama/qwen3" names its runner first: only the model's own name says who made it.
        let own = (model ?? "").lowercased().components(separatedBy: "/").last ?? ""
        if let maker = makers.first(where: { own.contains($0.0) })?.1 { return maker }
        let tool = Rules.harness(harness).lowercased()
        return tool == "codex" ? "openai" : tool
    }
    @MainActor private static var own: [String: NSImage?] = [:]
    @MainActor static func image(_ id: String, dark: Bool) -> NSImage? {
        let key = dark ? "\(id)-dark" : id, folder = NSHomeDirectory() + "/Library/Application Support/InfoWindow/marks/"
        if let had = own[key] { return had }
        let image = id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } ? [key, id].lazy.compactMap { NSImage(contentsOfFile: "\(folder)\($0).svg") }.first : nil
        own[key] = .some(image)
        return image
    }
}
struct MarkView: View {
    @Environment(\.look) var look
    let model: String?, harness: String, size: CGFloat
    init(model: String?, harness: String, size: CGFloat = 1.1) { self.model = model; self.harness = harness; self.size = size }
    var body: some View {
        let id = Mark.id(model: model, harness: harness)
        Group {
            if let image = Mark.image(id, dark: look.dark) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
            else {
                Text(Mark.name(id).prefix(1)).font(.system(size: look.u * size * 0.66, weight: .bold, design: .rounded)).foregroundStyle(look.ink)
                    .frame(width: look.u * size, height: look.u * size).background(look.axis.opacity(0.55), in: RoundedRectangle(cornerRadius: look.u * size * 0.28))
            }
        }.frame(width: look.u * size, height: look.u * size).accessibilityLabel(Mark.name(id))
    }
}
