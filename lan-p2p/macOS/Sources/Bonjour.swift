import Foundation
import Darwin
import dnssd

/// Advertise only on the interface where the Rust listener is actually bound.
/// Registration callbacks and deallocation run on the same (main) queue.
@MainActor
final class BonjourPublisher {
    private var registration: DNSServiceRef?
    private var result: ((Int32) -> Void)?

    func start(interface: Interface, tag: String, result: @escaping (Int32) -> Void) {
        stop()
        let index = if_nametoindex(interface.name)
        guard index != 0, tag.count == 16, tag.allSatisfy(\.isHexDigit) else {
            result(Int32(kDNSServiceErr_BadParam))
            return
        }

        // A new instance after rebinding avoids stale records for the previous IP.
        let instance = "LANP2P-\(tag)-\(UUID().uuidString.prefix(8).lowercased())"
        let fields = ["v":"1", "id":tag, "ip":interface.ip].mapValues { Data($0.utf8) }
        let txt = NetService.data(fromTXTRecord: fields)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var ref: DNSServiceRef?
        let status = txt.withUnsafeBytes { buffer in
            DNSServiceRegister(&ref, 0, index, instance, "_lanp2p._tcp", "local.", nil,
                Interface.port.bigEndian, UInt16(buffer.count), buffer.baseAddress,
                { service, _, error, _, _, _, raw in
                    guard let raw else { return }
                    MainActor.assumeIsolated {
                        let owner = Unmanaged<BonjourPublisher>.fromOpaque(raw).takeUnretainedValue()
                        guard service == owner.registration else { return }
                        let callback = owner.result
                        if error != 0 { owner.stop() }
                        callback?(error)
                    }
                }, context)
        }
        guard status == 0, let ref else { result(status); return }
        registration = ref
        self.result = result
        let queued = DNSServiceSetDispatchQueue(ref, .main)
        if queued != 0 { stop(); result(queued) }
    }

    func stop() {
        if let registration { DNSServiceRefDeallocate(registration) }
        registration = nil
        result = nil
    }

    deinit {
        if let registration { DNSServiceRefDeallocate(registration) }
    }
}
