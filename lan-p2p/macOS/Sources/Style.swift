import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
    static let brand = Color(rgb: 0x08765d)
    static let ink = Color(rgb: 0x172e2b)
    static let muted = Color(rgb: 0x677c78)
    static let canvas = Color(rgb: 0xf6f8f8)
    static let subtle = Color(rgb: 0xe1e8e5)
    static let mist = Color(rgb: 0xe5f4ee)
    static let amber = Color(rgb: 0xa36515)
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: prominent ? 14 : 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(maxWidth: prominent ? .infinity : nil)
            .frame(height: prominent ? 42 : 34)
            .background(primary ? Color.brand : Color.white)
            .foregroundStyle(primary ? Color.white : Color.ink)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(primary ? Color.clear : Color.subtle))
            .opacity(enabled ? (configuration.isPressed ? 0.66 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [Color(rgb: 0x119472), Color(rgb: 0x005442)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: -3) {
                Image(systemName:"arrow.right").foregroundStyle(Color(rgb:0xd0fba1))
                Image(systemName:"arrow.left").foregroundStyle(.white)
            }.font(.system(size:14,weight:.bold))
        }.frame(width:28,height:28).accessibilityHidden(true)
    }
}

/// Draw the wallpaper in normalized coordinates so the curves match the device grid.
private struct Wallpaper: View {
    let tone: Int
    private static let palettes = [
        [0xecffc6,0x7fe1b8,0x00a58b,0x034739],
        [0xe1eaff,0x89b9ff,0x5151d6,0x231657],
        [0xffe8ce,0xffba72,0xfc626a,0x972442],
        [0xffecaa,0xffa27f,0xe94791,0x4b2595],
        [0xe2f3fd,0x98c6e5,0x387594,0x102f5b],
        [0xe7defd,0xbb9ee8,0x7657b6,0x382a63]
    ]
    var body: some View {
        Canvas { ctx, size in
            let colors = Self.palettes[tone % Self.palettes.count].map(Color.init(rgb:))
            ctx.scaleBy(x: size.width / 100, y: size.height / 100)
            let base = GraphicsContext.Shading.linearGradient(Gradient(colors: Array(colors.prefix(3))),
                startPoint: .zero, endPoint: CGPoint(x: 100, y: 80))
            let wave = GraphicsContext.Shading.linearGradient(Gradient(colors: [colors[0], colors[2], colors[3]]),
                startPoint: CGPoint(x: 13,y: 0), endPoint: CGPoint(x: 75,y: 100))
            ctx.fill(Path(CGRect(x:0,y:0,width:100,height:100)), with: base)
            if tone % 2 == 1 {
                ctx.translateBy(x:100, y:0)
                ctx.scaleBy(x:-1,y:1)
            }
            var sweep = Path()
            sweep.move(to: CGPoint(x:-4, y:77))
            sweep.addQuadCurve(to: CGPoint(x:105,y:3), control: CGPoint(x:18,y:9))
            sweep.addCurve(to: CGPoint(x:100,y:103), control1: CGPoint(x:40,y:35), control2: CGPoint(x:114,y:63))
            sweep.addLine(to: CGPoint(x:0,y:103))
            ctx.fill(sweep, with:wave)
            var ridge = Path()
            ridge.move(to: CGPoint(x:-4,y:81))
            ridge.addCurve(to: CGPoint(x:105,y:4),control1:CGPoint(x:40,y:62),control2:CGPoint(x:41,y:18))
            ridge.addQuadCurve(to: CGPoint(x:105,y:100),control:CGPoint(x:54,y:31))
            ridge.addLine(to: CGPoint(x:-1,y:100))
            ctx.fill(ridge, with:base)
            var curl = Path()
            curl.move(to: CGPoint(x:-5,y:101))
            curl.addCurve(to:CGPoint(x:105,y:14),control1:CGPoint(x:19,y:55),control2:CGPoint(x:83,y:70))
            curl.addLine(to:CGPoint(x:105,y:106))
            ctx.fill(curl, with:wave)
            var valley = Path()
            valley.move(to: CGPoint(x:-4,y:104))
            valley.addCurve(to:CGPoint(x:104,y:39),control1:CGPoint(x:31,y:78),control2:CGPoint(x:111,y:96))
            valley.addLine(to:CGPoint(x:104,y:107))
            ctx.opacity = 0.84
            ctx.fill(valley, with:base)
            var peak = Path()
            peak.move(to: CGPoint(x:25,y:105))
            peak.addCurve(to:CGPoint(x:108,y:58),control1:CGPoint(x:91,y:71),control2:CGPoint(x:89,y:99))
            peak.addLine(to:CGPoint(x:108,y:108))
            ctx.fill(peak, with:.color(colors[3]))
        }
    }
}

struct Phone: View {
    let tone: Int
    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 8.6).fill(Color(rgb:0x202329))
            Wallpaper(tone: tone)
                .clipShape(RoundedRectangle(cornerRadius: 6.5)).padding(2.4)
            Circle().fill(.black).frame(width:3.2,height:3.2).offset(y:4.7)
            Capsule().fill(Color.white.opacity(0.95)).frame(width:14,height:1.5).offset(y:67)
        }
        .frame(width:36,height:74)
        .overlay(RoundedRectangle(cornerRadius:8.6).stroke(Color(rgb:0x929ba5),lineWidth:0.8))
        .shadow(color:.black.opacity(0.15),radius:2,y:2)
        .accessibilityHidden(true)
    }
}

struct DeviceArt: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.brand.opacity(0.06)).frame(width:175,height:175)
            Circle().stroke(Color.brand.opacity(0.1),lineWidth:1).frame(width:207,height:207)
            VStack(spacing:0) {
                RoundedRectangle(cornerRadius:9).fill(Color(white:0.17)).frame(width:125,height:82)
                    .overlay(Wallpaper(tone:0).clipShape(RoundedRectangle(cornerRadius:6)).padding(4))
                    .overlay(Image(systemName:"arrow.left.arrow.right").font(.system(size:28,weight:.semibold)).foregroundColor(.white))
                Capsule().fill(Color(white:0.62)).frame(width:145,height:6)
            }.offset(x:-12)
            Phone(tone:0).scaleEffect(1.12).offset(x:55,y:15)
            Image(systemName:"sparkle").font(.title).foregroundStyle(Color.teal).offset(x:-76,y:-54)
            Image(systemName:"sparkle").foregroundStyle(Color.teal).offset(x:65,y:-60)
        }.frame(width:224,height:171)
    }
}
