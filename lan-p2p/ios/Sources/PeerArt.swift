import SwiftUI

/// Scales to the caller's frame, including the small icons in the share extension.
struct PeerArt: View {
    let deviceID: String
    let online: Bool

    // Match Compose's stable wallpaper choice, independent of a rename or IP change.
    private static let palettes: [[UInt32]] = [
        [0xecffc6, 0x7fe1b8, 0x00a58b, 0x034739],
        [0xe1eaff, 0x89b9ff, 0x5151d6, 0x231657],
        [0xffe8ce, 0xffba72, 0xfc626a, 0x972442],
        [0xffecaa, 0xffa27f, 0xe94791, 0x4b2595],
        [0xe2f3fd, 0x98c6e5, 0x387594, 0x102f5b],
        [0xe7defd, 0xbb9ee8, 0x7657b6, 0x382a63]
    ]

    private static func color(_ rgb: UInt32) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    var body: some View {
        let hash = deviceID.utf16.reduce(Int32(0)) { ($0 &* 31) &+ Int32($1) }
        let count = Self.palettes.count
        let tone = (Int(hash) % count + count) % count
        let colors = (online ? Self.palettes[tone] : [0xf5f9f8, 0xcdd8d9, 0x92a3ac, 0x4d5d6a]).map(Self.color)

        Canvas { context, size in
            let scale = min(size.width / 128, size.height / 98)
            context.translateBy(x: (size.width - scale * 128) / 2, y: (size.height - scale * 98) / 2)
            context.scaleBy(x: scale, y: scale)
            let metal: [UInt32] = [0x757b86, 0xe1e4e7, 0xb3bbc3, 0xe3e6e7, 0x7f8b99]
            let frame = GraphicsContext.Shading.linearGradient(
                Gradient(colors: metal.map(Self.color)),
                startPoint: CGPoint(x: 2, y: 0), endPoint: CGPoint(x: 126, y: 0))
            let bezel = GraphicsContext.Shading.color(Self.color(0x202329))
            context.fill(Path(ellipseIn: CGRect(x: 8, y: 80, width: 112, height: 8)),
                         with: .color(.black.opacity(0.08)))
            context.fill(Path(roundedRect: CGRect(x: 11, y: 10, width: 106, height: 68), cornerRadius: 6),
                         with: frame)
            context.fill(Path(roundedRect: CGRect(x: 12, y: 11, width: 104, height: 66), cornerRadius: 5),
                         with: bezel)

            var screen = context
            let panel = Path(roundedRect: CGRect(x: 15.5, y: 14.5, width: 97, height: 59), cornerRadius: 2)
            screen.clip(to: panel)
            if !tone.isMultiple(of: 2) {
                screen.translateBy(x: 128, y: 0)
                screen.scaleBy(x: -1, y: 1)
            }
            let light = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [colors[0], colors[1], colors[2]]),
                startPoint: CGPoint(x: 17, y: 14), endPoint: CGPoint(x: 105, y: 70))
            let deep = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [colors[0], colors[2], colors[3]]),
                startPoint: CGPoint(x: 21, y: 8), endPoint: CGPoint(x: 91, y: 79))
            screen.fill(panel, with: light)
            let sweep = Path { path in
                path.move(to: CGPoint(x: 10, y: 71))
                path.addQuadCurve(to: CGPoint(x: 112, y: 12), control: CGPoint(x: 37, y: 18))
                path.addCurve(to: CGPoint(x: 93, y: 80), control1: CGPoint(x: 62, y: 31),
                              control2: CGPoint(x: 91, y: 59))
                path.addLine(to: CGPoint(x: 10, y: 80))
                path.closeSubpath()
            }
            screen.fill(sweep, with: deep)
            let fold = Path { path in
                path.move(to: CGPoint(x: 5, y: 80))
                path.addCurve(to: CGPoint(x: 118, y: 16), control1: CGPoint(x: 36, y: 40),
                              control2: CGPoint(x: 76, y: 70))
                path.addLine(to: CGPoint(x: 118, y: 80))
                path.closeSubpath()
            }
            screen.fill(fold, with: light)
            let curl = Path { path in
                path.move(to: CGPoint(x: 30, y: 81))
                path.addQuadCurve(to: CGPoint(x: 117, y: 37), control: CGPoint(x: 105, y: 61))
                path.addLine(to: CGPoint(x: 117, y: 81))
                path.closeSubpath()
            }
            screen.fill(curl, with: deep)
            context.fill(Path(roundedRect: CGRect(x: 57, y: 13, width: 14, height: 4.5), cornerRadius: 1.5),
                         with: bezel)
            let base = Path { path in
                path.move(to: CGPoint(x: 2, y: 77))
                path.addLine(to: CGPoint(x: 126, y: 77))
                path.addQuadCurve(to: CGPoint(x: 118, y: 83), control: CGPoint(x: 125, y: 83))
                path.addLine(to: CGPoint(x: 10, y: 83))
                path.addQuadCurve(to: CGPoint(x: 2, y: 77), control: CGPoint(x: 2, y: 83))
            }
            context.fill(base, with: frame)
            context.fill(Path(roundedRect: CGRect(x: 51, y: 77, width: 26, height: 2), cornerRadius: 1),
                         with: .color(Self.color(0x6e7582)))
        }
        .opacity(online ? 1 : 0.62)
        .accessibilityHidden(true)
    }
}
