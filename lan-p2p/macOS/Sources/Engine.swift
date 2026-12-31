import Foundation


// A bundled, persistent Rust process owns identities, network I/O and the invitation.
// Serialized messages stay inside anonymous pipes. EOF ends the service.
final class Engine {
    private let process = Process()
    private let input = Pipe()
    private let queue = DispatchQueue(label: "dev.lanp2p.writer")
    private let output = Pipe()
    private let errors = Pipe()

    func start(address: String, inbox: URL, name: String, onLine: @escaping (Data) -> Void,
               onExit: @escaping (String) -> Void) throws {
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lan-p2p")
        process.arguments = ["desktop", "--bind", address, "--inbox", inbox.path,
                             "--name", name]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let err = errors.fileHandleForReading
        process.terminationHandler = { _ in
            let text = String(decoding: err.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async { onExit(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        try process.run()
        let source = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = Data()
            while true {
                let chunk = source.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    DispatchQueue.main.async { onLine(line) }
                }
            }
        }
    }

    func send(_ fields: [String: String]) {
        let handle = input.fileHandleForWriting
        queue.async {
            guard var data = try? JSONSerialization.data(withJSONObject: fields) else { return }
            data.append(10)
            try? handle.write(contentsOf: data)
        }
    }

    func stop() {
        let handle = input.fileHandleForWriting
        if process.isRunning { send(["op":"stop"]) }
        queue.sync { try? handle.close() }
        if process.isRunning { process.waitUntilExit() }
    }
}

