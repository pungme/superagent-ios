import Foundation
import Network
import os

private let log = Logger(subsystem: "dev.superagent.ios", category: "direct")

/// Where the Mac says it listens on its own network. Kept between launches once it has worked.
struct DirectOffer: Codable, Equatable, Sendable {
    var v: Int
    var port: Int
    var hosts: [String]
}

/// Whether this device is on the same local network as an address, from its own Wi-Fi or cable
/// port. Asked before anything is sent: away from the Mac's network nothing is tried, and iOS has
/// nothing to ask the person about.
enum DirectReach {
    struct Interface: Equatable { var address: UInt32; var mask: UInt32 }

    static func ip(_ s: String) -> UInt32? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var n: UInt32 = 0
        for p in parts { guard let b = UInt8(p) else { return nil }; n = n << 8 | UInt32(b) }
        return n
    }
    static func isPrivate(_ n: UInt32) -> Bool { n >> 24 == 10 || n >> 20 == 0xAC1 || n >> 16 == 0xC0A8 }

    /// The Mac's addresses that are on this device's own network.
    static func near(_ hosts: [String], interfaces: [Interface] = interfaces()) -> [String] {
        hosts.filter { h in
            guard let n = ip(h), isPrivate(n) else { return false }
            return interfaces.contains { $0.mask != 0 && $0.address & $0.mask == n & $0.mask }
        }
    }

    static func interfaces() -> [Interface] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var out: [Interface] = []
        for p in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let i = p?.pointee, let a = i.ifa_addr, let m = i.ifa_netmask, a.pointee.sa_family == UInt8(AF_INET),
                  i.ifa_flags & UInt32(IFF_UP) != 0, String(cString: i.ifa_name).hasPrefix("en") else { continue }
            func value(_ s: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                s.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            }
            out.append(Interface(address: value(a), mask: value(m)))
        }
        return out
    }
}

/// A socket straight to the Mac on the same Wi-Fi: the handshake (DirectCrypto.swift), then frames
/// of a 4-byte length and the same sealed text the relay carries. `.opened` comes once the Mac has
/// proved itself; `keys` are this connection's own from then on.
final class DirectTransport: Transport, @unchecked Sendable {
    /// No answer from the Mac within this: a network that keeps its devices apart, or not our Mac.
    static let limit: TimeInterval = 1.5
    /// iOS was told not to let the app onto the local network.
    static let deniedCode = -65570
    static let maxFrame = 8 * 1024 * 1024

    let host: String
    private let connection: NWConnection
    private let handshake: DirectHandshake
    private let queue = DispatchQueue(label: "direct-link")
    private let handler: @Sendable (RelayTransport.Event) -> Void
    private let lock = NSLock()
    private var _keys: DeviceKeys?
    var keys: DeviceKeys? { lock.withLock { _keys } }
    /// On `queue` only.
    private var done = false
    private var open = false

    init(host: String, port: Int, secret: Data, machineId: String, handler: @escaping @Sendable (RelayTransport.Event) -> Void) {
        self.host = host
        self.handler = handler
        handshake = DirectHandshake(secret: secret, machineId: machineId)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let how = NWParameters(tls: nil, tcp: tcp)
        how.prohibitedInterfaceTypes = [.cellular]
        how.preferNoProxies = true
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 1, using: how)
    }

    func connect(relay: String, machineId: String) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.connection.send(content: self.handshake.hello, completion: .contentProcessed { _ in })
                self.connection.receive(minimumIncompleteLength: DirectHandshake.bytes, maximumLength: DirectHandshake.bytes) { [weak self] data, _, _, _ in
                    guard let self, !self.done else { return }
                    guard let data, let keys = self.handshake.finish(data) else { return self.finish(-1, "not our Mac") }
                    self.lock.withLock { self._keys = keys }
                    self.open = true
                    self.handler(.opened)
                    self.readFrame()
                }
            case .waiting(let error):
                // Nothing here waits for a network: the relay is there meanwhile.
                let denied = self.connection.currentPath?.unsatisfiedReason == .localNetworkDenied
                if denied { return self.finish(Self.deniedCode, "local network not allowed") }
                // Superagent on the Mac is not running (or moved to another port): no need to wait.
                if error == .posix(.ECONNREFUSED) { return self.finish(-1, "nobody listens there") }
                // Also what iOS reports while its question is on screen: left to the limit below.
                log.info("waiting: \(error.localizedDescription, privacy: .public)")
            case .failed(let error): self.finish(-1, error.localizedDescription)
            default: break
            }
        }
        // Wi-Fi gone (out of the door, switched off): said at once, not after a ping goes unanswered.
        connection.viabilityUpdateHandler = { [weak self] viable in
            guard let self, self.open, !viable else { return }
            self.finish(-1, "the Wi-Fi went")
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.limit) { [weak self] in
            guard let self, !self.open else { return }
            self.finish(-1, "no answer on this network")
        }
    }

    func send(_ text: String) {
        // Never a word to whoever is at that address before it has proved to be our Mac.
        guard keys != nil else { return }
        connection.send(content: Self.framed(text), completion: .contentProcessed { [weak self] error in
            if let error { self?.finish(-1, error.localizedDescription) }
        })
    }

    func close() { queue.async { self.finish(1000, "closed") } }

    func sendLast(_ text: String) {
        guard keys != nil else { return close() }
        connection.send(content: Self.framed(text), completion: .contentProcessed { _ in self.close() })
        queue.asyncAfter(deadline: .now() + lastWordLimit) { self.finish(1000, "closed") }
    }

    private static func framed(_ text: String) -> Data {
        let body = Data(text.utf8)
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }

    private func readFrame() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, error in
            guard let self, !self.done else { return }
            guard let head, head.count == 4 else { return self.finish(-1, error?.localizedDescription ?? "the Mac closed the link") }
            let size = head.reduce(0) { $0 << 8 | Int($1) }
            guard size > 0, size <= Self.maxFrame else { return self.finish(-1, "bad frame") }
            self.connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] body, _, _, error in
                guard let self, !self.done else { return }
                guard let body, body.count == size, let text = String(data: body, encoding: .utf8) else {
                    return self.finish(-1, error?.localizedDescription ?? "the Mac closed the link")
                }
                self.handler(.text(text))
                self.readFrame()
            }
        }
    }

    private func finish(_ code: Int, _ reason: String) {
        if done { return }
        done = true
        log.info("closed code=\(code) reason=\(reason, privacy: .public)")
        connection.stateUpdateHandler = nil
        connection.viabilityUpdateHandler = nil
        connection.cancel()
        handler(.closed(code: code, reason: reason))
    }
}
