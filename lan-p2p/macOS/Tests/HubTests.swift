// Run independently of the app with Sources/{Hub,AddressHints,Bonjour}.swift.
// No GUI, real connection, real device identities or invitations are used.
import Foundation

@MainActor
private final class TestInbox: ReceiptNotifications {
    var prompts = Set<String>()
    var receipts = [String]()
    var sentNotices = [(count: Int, lastName: String, folder: String?, receiver: String)]()
    func request(_ item: Incoming, from name: String) { prompts.insert(item.receiptID) }
    func withdraw(_ item: Incoming) { prompts.remove(item.receiptID) }
    func received(name:String, path:String, from sender:String) { receipts.append(path) }
    func sent(count: Int, lastName: String, folder: String?, to receiver: String) {
        sentNotices.append((count, lastName, folder, receiver))
    }
}

@main
struct HubTests {
    @MainActor static func main() throws {
        let hub = Hub()
        hub.isPreview = true
        let alerts = TestInbox()
        hub.alerts = alerts
        let midnight = Date(timeIntervalSince1970: 0)
        precondition(InboxLocation.day(midnight, zone:TimeZone(secondsFromGMT: -3600)!) == "1969-12-31")
        precondition(InboxLocation.day(midnight, zone:TimeZone(secondsFromGMT: 28800)!) == "1970-01-01")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let day = "2026-12-23"
        try FileManager.default.createDirectory(at:root.appendingPathComponent(day),withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appendingPathComponent(day).appendingPathComponent("录屏 (1).mp4")
        try Data([1,2,3]).write(to:path)
        precondition(InboxLocation.file(in:root,day:day,name:path.lastPathComponent) == path)
        precondition(InboxLocation.file(in:root,day:day,name:"../outside.app") == nil)
        precondition(InboxLocation.file(in:root,day:"../outside",name:"video") == nil)
        try FileManager.default.createSymbolicLink(at:root.appendingPathComponent(day).appendingPathComponent("shortcut"),
                                                   withDestinationURL:root.deletingLastPathComponent())
        precondition(InboxLocation.file(in:root,day:day,name:"shortcut") == nil)
        func event(_ values: [String: Any]) {
            hub.handle(try! JSONSerialization.data(withJSONObject: values))
            precondition(hub.error == nil)
        }
        let first = String(repeating: "a", count: 64)
        let second = String(repeating: "b", count: 64)
        let expiry = Date().addingTimeInterval(86400).timeIntervalSince1970
        func peers(_ autoAccept: Bool = false) {
            event(["type":"peers", "devices":[
                ["id":first,"name":"Phone","nickname":autoAccept ? "回归机" : "",
                 "expires":expiry,"autoAccept":autoAccept],
                ["id":second,"name":"Phone","nickname":"","expires":expiry,"autoAccept":false]
            ]])
        }
        event(["type":"ready"])
        peers()
        precondition(hub.devices.count == 2 && hub.onlineCount == 0)
        precondition(hub.title(for:first) != hub.title(for:second))
        peers(true)
        precondition(hub.title(for:first) == "回归机" && hub.device(first)!.autoAccept)
        precondition(hub.title(for:second) == "Phone" && !hub.device(second)!.autoAccept)
        event(["type":"online","id":first,"ip":"192.168.0.2"])
        precondition(hub.onlineCount == 1)
        hub.onlineOnly = true
        precondition(hub.visible.map(\.id) == [first])

        // Approval for a background upload only reserves a single file.
        // The later HTTPS request receives its own progress ID and receipt.
        event(["type":"incoming", "job":91, "id":second, "name":"test.mov", "total":42])
        precondition(hub.transferCount == 1 && alerts.prompts.count == 1)
        event(["type":"reserved", "job":91, "id":second])
        precondition(hub.transferCount == 0 && alerts.prompts.isEmpty)
        precondition(alerts.receipts.isEmpty && hub.entries.isEmpty)

        // Approvals are scoped by job, including simultaneous files from one phone.
        for job in [10,11,12] {
            event(["type":"incoming","job":job,"id":second,"name":"a.mov","total":30])
        }
        precondition(hub.transferCount == 3 && alerts.prompts.count == 3)
        let firstRequest = hub.requests[0]
        hub.decide(firstRequest, accept:false)
        hub.decide(firstRequest, accept:true)
        precondition(hub.requests.map(\.id) == [11,12])
        event(["type":"failed","job":10,"id":second,"sending":false,"error":"已拒绝接收"])
        event(["type":"failed","job":12,"id":second,"sending":false,"error":"对方取消"])

        // Finder staging -> Push confirm batch -> folder preserved
        hub.stageExternalFiles([path], sourceLabel: "来自访达")
        precondition(hub.pendingDropURLs == [path] && hub.pendingSourceLabel == "来自访达")
        if let target = hub.device(first) {
            precondition(hub.stageAndConfirm([path], to: target))
            precondition(hub.pendingDropURLs.isEmpty)
            if case .confirmBatch(let staged) = hub.panel {
                precondition(staged.peer == first && staged.files.count == 1)
            } else {
                preconditionFailure("expected confirmBatch panel")
            }
            hub.panel = nil
        }
        precondition(hub.requests.map(\.id) == [11])
        hub.decide(hub.requests[0], accept:true)
        event(["type":"progress","id":second,"sending":false,"job":11,"done":20,"total":30])
        precondition(hub.requests.isEmpty && hub.jobs[11]!.done == 20)
        event(["type":"finished","id":second,"sending":false,"job":11,"name":"a.mov","total":30,"path":"/tmp/a.mov"])
        precondition(hub.entries[0].path == "/tmp/a.mov" && hub.jobs.isEmpty)
        precondition(alerts.prompts.isEmpty && alerts.receipts == ["/tmp/a.mov"])
        // A notification from a prior process cannot approve a reused job number.
        for job in [10,11] {
            event(["type":"incoming","job":job,"id":first,"name":"clip.mov","total":2048])
        }
        hub.decide(firstRequest,accept:true)
        precondition(hub.requests.count == 2 && alerts.prompts.count == 2)
        hub.decide(hub.requests[1],accept:false)
        precondition(hub.requests.map(\.id) == [10] && alerts.prompts.count == 1)
        hub.decide(hub.requests[0],accept:true)
        precondition(alerts.prompts.isEmpty)
        event(["type":"failed","job":10,"id":first,"sending":false,"error":"已取消"])
        event(["type":"failed","job":11,"id":first,"sending":false,"error":"已拒绝接收"])

        // A queued offer isn't a completed send. A retry must keep the original peer.
        let url = URL(fileURLWithPath:CommandLine.arguments[0])
        precondition(hub.drop(hub.device(first)!, [url]))
        guard case .confirm(let file) = hub.panel else { fatalError("Expected confirmation") }
        hub.send(file)
        event(["type":"offered","id":first])
        precondition(hub.entries.count == 1 && hub.outgoing[first] != nil)
        precondition(hub.queued.count == 1 && hub.transferCount == 1)
        event(["type":"declined","id":first])
        precondition(hub.entries[0].retry?.peer == first && hub.outgoing.isEmpty)
        hub.send(file)
        event(["type":"offered","id":first])
        event(["type":"progress","id":first,"sending":true,"job":13,"done":1,"total":30,"name":"out.mov"])
        event(["type":"progress","id":second,"sending":false,"job":14,"done":6,"total":30,"name":"in.mov"])
        precondition(hub.queued.isEmpty && hub.jobs.count == 2 && hub.transferCount == 2)
        precondition(hub.jobs[14]?.name == "in.mov" && hub.jobs[14]?.fraction == 0.2)
        event(["type":"failed","job":14,"id":second,"sending":false,"error":"网络异常"])
        hub.abort(hub.jobs[13]!)
        event(["type":"failed","id":first,"sending":true,"job":13,"error":"已取消"])
        precondition(hub.cancelling.isEmpty && hub.outgoing.isEmpty && hub.jobs.isEmpty)
        precondition(hub.entries[0].retry?.file == url)
        print("Mac Hub tests passed")
    }
}
