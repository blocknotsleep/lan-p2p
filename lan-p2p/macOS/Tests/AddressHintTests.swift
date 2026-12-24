import Foundation

@main
enum AddressHintTests {
    static func main() {
        var hints = AddressHints()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let phone = "192.168.42.8"
        func targets(_ time: TimeInterval) -> Set<String> {
            hints.due(at: start.addingTimeInterval(time), active: ["a","b","c"])
        }
        hints.note(id: "a", ip: phone, at: start)
        hints.note(id: "b", ip: "127.0.0.1", at: start)
        hints.note(id: "c", ip: "8.8.8.8", at: start)
        precondition(targets(6).isEmpty)
        precondition(targets(10) == [phone])
        precondition(targets(17).isEmpty)
        precondition(targets(18) == [phone])
        // Each verified heartbeat replaces the last known route and restarts the timer.
        let moved = "10.0.5.5"
        hints.note(id: "a", ip: moved, at: start.addingTimeInterval(29))
        precondition(targets(34).isEmpty)
        precondition(targets(39) == [moved])
        precondition(hints.due(at: start.addingTimeInterval(53), active: []).isEmpty)
        precondition(targets(209).isEmpty)
        hints.note(id: "a", ip: moved, at: start)
        hints.retain([])
        precondition(targets(12).isEmpty)
        print("Mac address hint tests passed")
    }
}
