import Foundation
import Network

/// Routed private subnets may not forward multicast. Hints contain only the
/// Bonjour tag. The receiver must authenticate the source with pinned TLS.
struct AddressHints {
    private struct Contact {
        let ip: String
        let lastSeen: Date
        var next: Date
        var interval: TimeInterval = 8
    }
    private var contacts = [String: Contact]()

    static func local(_ address: String) -> Bool {
        guard let ip = IPv4Address(address) else { return false }
        let octets = Array(ip.rawValue)
        switch (octets[0], octets[1]) {
        case (10,_), (172,16...31), (192,168), (169,254): return true
        default: return false
        }
    }

    mutating func note(id: String, ip: String, at date: Date) {
        guard Self.local(ip) else { contacts[id] = nil; return }
        contacts[id] = Contact(ip:ip, lastSeen:date, next:date.addingTimeInterval(10))
    }

    mutating func retain(_ trusted: Set<String>) {
        contacts = contacts.filter { trusted.contains($0.key) }
    }

    mutating func due(at date: Date, active: Set<String>) -> Set<String> {
        contacts = contacts.filter { (0..<180).contains(date.timeIntervalSince($0.value.lastSeen)) }
        var targets = Set<String>()
        for (id, var contact) in contacts where active.contains(id) && date >= contact.next {
            targets.insert(contact.ip)
            contact.next = date.addingTimeInterval(contact.interval)
            contact.interval = min(contact.interval * 2, 30)
            contacts[id] = contact
        }
        return targets
    }

    static func notify(_ ip: String, from source: String, tag: String) {
        guard Self.local(source), Self.local(ip), ip != source,
              let src = IPv4Address(source), let dest = IPv4Address(ip) else { return }
        let params = NWParameters.udp
        params.requiredLocalEndpoint = .hostPort(host:.ipv4(src), port:.any)
        let connection = NWConnection(host:.ipv4(dest), port:47832, using:params)
        connection.start(queue:.main)
        connection.send(content:Data("LANP2P/1 \(tag)".utf8), completion:.contentProcessed { _ in
            connection.cancel()
        })
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { connection.cancel() }
    }
}
