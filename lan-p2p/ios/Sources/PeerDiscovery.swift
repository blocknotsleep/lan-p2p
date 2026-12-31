import Foundation
import Darwin

/// Bonjour locates candidates only. Rust's authenticated poll is the only
/// operation allowed to update the remembered address for a paired identity.
enum PeerDiscovery {
    @MainActor
    static func probe(_ peer: Device) async -> (device: Device, reply: Reply)? {
        guard !Task.isCancelled, !peer.expired else { return nil }
        if let reply = try? await Native.call("ping", ["peerId": peer.id, "address": peer.address, "name": LocalDeviceName.current]) {
            // A terminal rejection or expiry must not trigger another search.
            guard !Task.isCancelled else { return nil }
            return (peer, reply)
        }
        let tag = peer.peerTag
        guard !Task.isCancelled, !peer.expired, tag.utf8.count == 16,
              tag.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }

        let search = LocalServiceSearch(tag: tag, excluding: peer.address)
        defer { search.stop() }
        for await address in search.candidates() {
            guard !Task.isCancelled, !peer.expired, search.isSearching else { return nil }
            guard let reply = try? await Native.call("ping", ["peerId": peer.id, "address": address, "name": LocalDeviceName.current]) else {
                continue
            }
            guard !Task.isCancelled else { return nil }
            guard reply.state == "online" else { return (peer, reply) }
            var updated = peer
            updated.address = address
            return (updated, reply)
        }
        return nil
    }
}

/// Created on MainActor so the browser, resolvers and timeout share the main
/// run loop. Each search has its own delegates, including in a share extension.
private final class LocalServiceSearch: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let tag: String
    private let browser = NetServiceBrowser()
    private var services = [String: NetService]()
    private var instances = Set<String>()
    private var endpoints: Set<String>
    private var output: AsyncStream<String>.Continuation?
    private var timeout: DispatchWorkItem?
    var isSearching: Bool { output != nil }

    init(tag: String, excluding address: String) {
        self.tag = tag
        endpoints = [address]
        super.init()
    }

    func candidates() -> AsyncStream<String> {
        AsyncStream { continuation in
            output = continuation
            let deadline = DispatchWorkItem { [weak self] in self?.stop() }
            timeout = deadline
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: deadline)
            browser.delegate = self
            browser.searchForServices(ofType: "_lanp2p._tcp.", inDomain: "local.")
        }
    }

    func stop() {
        guard let output else { return }
        self.output = nil
        timeout?.cancel()
        timeout = nil
        browser.delegate = nil
        browser.stop()
        for service in services.values {
            service.delegate = nil
            service.stop()
        }
        services.removeAll()
        output.finish()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        stop()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        let name = service.name.lowercased()
        let prefix = "lanp2p-\(tag)-"
        guard isSearching, name.hasPrefix(prefix), name.count > prefix.count,
              instances.count < 6, instances.insert(name).inserted else { return }
        services[name] = service
        service.delegate = self
        service.resolve(withTimeout: 2.5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let removed = services.removeValue(forKey: service.name.lowercased())
        removed?.delegate = nil
        removed?.stop()
    }

    func netServiceDidResolveAddress(_ service: NetService) {
        guard isSearching, services[service.name.lowercased()] === service,
              let data = service.txtRecordData() else { return }
        let txt = NetService.dictionary(fromTXTRecord: data)
        guard txt["v"] == Data("1".utf8), txt["id"] == Data(tag.utf8),
              let raw = txt["ip"], let ip = String(data: raw, encoding: .ascii),
              let endpoint = Self.candidate(ip, port: service.port, addresses: service.addresses ?? []),
              endpoints.insert(endpoint).inserted else { return }
        output?.yield(endpoint)
    }

    // Match Android's private IPv4 and link-local scope. If DNS-SD yields A
    // records, the Mac's selected interface must be one of them. Some resolvers
    // yield only AAAA records, in which case the pinned poll still verifies IP.
    static func candidate(_ ip: String, port: Int, addresses: [Data]) -> String? {
        var target = in_addr()
        guard (1...65535).contains(port), !ip.utf8.contains(0),
              inet_pton(AF_INET, ip, &target) == 1 else { return nil }
        let address = UInt32(bigEndian: target.s_addr)
        let first = address >> 24
        let second = (address >> 16) & 255
        let local = first == 10 || (first == 172 && (16...31).contains(second)) ||
            (first == 192 && second == 168) || (first == 169 && second == 254)
        guard local else { return nil }
        var hasIPv4 = false
        var hasIPv6 = false
        for bytes in addresses where bytes.count >= MemoryLayout<sockaddr_in>.size {
            let host = bytes.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            if host.sin_family == sa_family_t(AF_INET) {
                hasIPv4 = true
                if host.sin_addr.s_addr == target.s_addr { return "\(ip):\(port)" }
            } else if host.sin_family == sa_family_t(AF_INET6), bytes.count >= MemoryLayout<sockaddr_in6>.size {
                hasIPv6 = true
            }
        }
        return !hasIPv4 && hasIPv6 ? "\(ip):\(port)" : nil
    }
}
