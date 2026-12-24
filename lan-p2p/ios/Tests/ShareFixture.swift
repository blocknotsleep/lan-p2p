import SwiftUI
import UniformTypeIdentifiers

// A separate simulator-only host. The production targets never compile this file.
@main
struct ShareFixture: App {
    @StateObject private var session = ShareSession()
    @State private var launched = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea()
                SharePanel(model: session, finish: {})
            }.task {
                guard !launched else { return }
                launched = true
                await run()
            }
        }
    }

    @MainActor private func run() async {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        func flag(_ name: String, _ value: String = "ok") throws {
            try Data(value.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        func waitFor(_ file: String) async throws {
            for _ in 0..<320 {
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path) { return }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            throw TransferError("Timed out awaiting test command")
        }
        var step = "pair"
        do {
            let file = directory.appendingPathComponent("invitations")
            let tokens = try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
            try FileManager.default.removeItem(at: file)
            for token in tokens {
                try await Native.call("pair", ["name": "Test iPhone", "invite": token])
            }
            step = "peers"
            let known = try await Native.call("peers").peers ?? []
            guard known.count == tokens.count,
                  let target = known.first(where: { $0.name == "Studio" }) else { throw TransferError("Peers") }
            try await Native.call("preferences", ["peerId":target.id, "nickname":"Studio", "autoAccept":true])
            let updated = try await Native.call("peers").peers ?? []
            guard updated.filter(\.autoAccept).map(\.id) == [target.id] else { throw TransferError("Preferences") }
            step = "prepare"
            let providers: [NSItemProvider] = ["log.txt","recording.bin"].map { name in
                let url = directory.appendingPathComponent(name)
                let type = name.hasSuffix(".txt") ? UTType.plainText : UTType.data
                let item = NSItemProvider()
                item.suggestedName = name
                item.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [],
                                                visibility: .all) { done in
                    done(url, false, nil)
                    return nil
                }
                return item
            }
            session.start(providers)
            for _ in 0..<200 {
                if session.online.count == tokens.count && session.fileSize != nil { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard session.online.count == tokens.count, session.fileSize != nil else {
                throw TransferError("No online target")
            }
            try flag("ready")
            try await waitFor("select")
            step = "send"
            session.send(target)
            session.send(target) // A second touch must not duplicate the request.
            for _ in 0..<400 {
                if session.delivered || session.problem != nil { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard session.completed == 2, session.delivered else { throw TransferError("Incomplete") }
            step = "history"
            let entries = TransferHistory.recent()
            guard entries.map(\.name) == ["recording.bin","log.txt"],
                  entries.allSatisfy({ !$0.received && $0.peer == "Studio" }) else { throw TransferError("History") }
            try flag("delivered")
            step = "receive"
            try await waitFor("receive")
            let response = try await Native.call("ping", ["peerId": target.id,"address": target.address])
            guard let offer = response.offer else { throw TransferError("Missing offer") }
            let saved = try await Native.call("receive", ["peerId":target.id,"address":target.address,
                "dir":Native.inbox.path,"offerId":offer.id,"job":UUID().uuidString])
            guard let received = saved.name, Native.localFile(received) != nil else { throw TransferError("Missing file") }
            TransferHistory.record(name: received, peer: target.title, received: true)
            guard TransferHistory.recent().count == 3 else { throw TransferError("History") }
            try flag("passed")
        } catch {
            try? flag("failed", step)
        }
        session.cleanUp()
    }
}
