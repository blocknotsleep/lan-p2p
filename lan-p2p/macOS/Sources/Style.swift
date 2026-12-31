import SwiftUI
import AppKit

private func adaptive(light: Int, dark: Int, alpha: CGFloat = 1) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        return NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    })
}

extension Color {
    static let brand = adaptive(light: 0x007AFF, dark: 0x0A84FF)
    static let ink = Color.primary
    static let muted = Color.secondary
    static let canvas = adaptive(light: 0xF5F5F7, dark: 0x161618)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x242428)
    static let subtle = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.08)
    })
    static let mist = Color.brand.opacity(0.12)
    static let online = adaptive(light: 0x34C759, dark: 0x30D158)
    static let amber = adaptive(light: 0xFF9500, dark: 0xFF9F0A)
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: prominent ? 13 : 12, weight: .medium))
            .padding(.horizontal, prominent ? 14 : 11)
            .frame(maxWidth: prominent ? .infinity : nil)
            .frame(height: prominent ? 34 : 28)
            .background(primary ? Color.brand : Color.primary.opacity(0.06))
            .foregroundStyle(primary ? Color.white : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(primary ? Color.clear : Color.subtle, lineWidth: 0.5))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}

struct Mark: View {
    var size: CGFloat = 22
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.17, green: 0.57, blue: 1.0), Color(red: 0.0, green: 0.38, blue: 0.87)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: size * 0.48, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Crisp SF-Symbol hardware glyph badge replacing decorative vector wallpapers.
struct DeviceGlyph: View {
    let name: String
    let online: Bool
    var size: CGFloat = 32

    private var symbol: String {
        let lower = name.lowercased()
        if lower.contains("ipad") || lower.contains("pad") || lower.contains("tab") { return "ipad" }
        if lower.contains("mac") || lower.contains("book") || lower.contains("pc") { return "laptopcomputer" }
        return "iphone"
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(online ? Color.brand.opacity(0.12) : Color.primary.opacity(0.06))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.48, weight: .medium))
                        .foregroundStyle(online ? Color.brand : Color.secondary)
                )
            if online {
                Circle()
                    .fill(Color.online)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color.surface, lineWidth: 1.5))
                    .offset(x: 1.5, y: 1.5)
            }
        }
        .accessibilityHidden(true)
    }
}
