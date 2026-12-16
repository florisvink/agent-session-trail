import AppKit
import SwiftUI

/// Official agent logos, loaded from SVG (NSImage renders SVG natively).
/// Shipped in the app's Resources by scripts/build-app.sh; during `swift run` they're read from Resources/logos.
enum AgentLogos {
    private static let images: [String: NSImage] = {
        var out: [String: NSImage] = [:]
        for name in ["copilot", "claude", "hermes", "hermes-dark"] {
            if let url = url(for: name), let image = NSImage(contentsOf: url) { out[name] = image }
        }
        return out
    }()

    private static func url(for name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "svg") { return url }
        let dev = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Views
            .deletingLastPathComponent() // AgentTrail
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // package root
            .appendingPathComponent("Resources/logos/\(name).svg")
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    static func image(_ name: String) -> NSImage? { images[name] }
}

struct AgentBadge: View {
    let agent: Agent
    var size: CGFloat = 20
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        logo
            .frame(width: size, height: size)
            .help(agent.displayName)
    }

    @ViewBuilder
    private var logo: some View {
        switch agent {
        case .copilot:
            glyph("copilot").foregroundStyle(Color(nsColor: .labelColor))
        case .claude:
            glyph("claude").foregroundStyle(agent.color)
        case .hermes:
            if let img = AgentLogos.image(colorScheme == .dark ? "hermes-dark" : "hermes") {
                Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
            } else {
                fallback
            }
        }
    }

    /// Monochrome marks are drawn as templates so they can take the brand / label color.
    @ViewBuilder
    private func glyph(_ name: String) -> some View {
        if let img = AgentLogos.image(name) {
            Image(nsImage: img).renderingMode(.template).resizable().interpolation(.high).scaledToFit()
        } else {
            fallback
        }
    }

    private var fallback: some View {
        Image(systemName: agent.symbol)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(agent.color.gradient))
    }
}
