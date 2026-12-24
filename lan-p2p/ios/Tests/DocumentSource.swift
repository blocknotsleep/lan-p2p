import SwiftUI
import UIKit

private let useSmallDocument = ProcessInfo.processInfo.arguments.contains("--small-document")

@main
struct ActivitySource: App {
    var body: some Scene {
        WindowGroup { ShareStart() }
    }
}

struct ShareStart: View {
    @State var show = false
    var body: some View {
        VStack {
            Text(useSmallDocument ? "分享测试文件 · 64 KiB" : "录屏测试文件 · 256 MiB")
            Button("系统分享") { show = true }
                .accessibilityIdentifier("fixture.start")
        }.sheet(isPresented: $show) { SystemShare(show: $show) }
    }
}
struct SystemShare: UIViewControllerRepresentable {
    @Binding var show: Bool
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            useSmallDocument ? "Sample.bin" : "Recording.bin")
        FileManager.default.createFile(atPath: url.path, contents: Data())
        let writer = try! FileHandle(forWritingTo: url)
        for i in 0..<(useSmallDocument ? 1 : 256) {
            let bytes = Data(repeating: useSmallDocument ? 0x53 : UInt8(i),
                             count: useSmallDocument ? 65536 : 1024 * 1024)
            try! writer.write(contentsOf: bytes)
        }
        try! writer.close()
        let panel = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        panel.completionWithItemsHandler = { _, _, _, _ in
            DispatchQueue.main.async { show = false }
        }
        return panel
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
