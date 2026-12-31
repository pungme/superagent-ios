import Foundation
import os

private let log = Logger(subsystem: "dev.superagent.ios", category: "transport")

/// What a Connection needs of a socket to the relay. A protocol so that tests
/// can stand a made-up one in its place.
protocol Transport: AnyObject, Sendable {
    func connect(relay: String, machineId: String)
    func send(_ text: String)
    func close()
    /// Sends this and closes once it is out, or after `lastWordLimit` when it cannot leave. Never waited for.
    func sendLast(_ text: String)
}
let lastWordLimit: TimeInterval = 2
extension Transport {
    func sendLast(_ text: String) { send(text); close() }
}

/// One WebSocket to the relay's client endpoint for a machine. Delivers raw text
/// frames (ciphertext, or the relay's own `{"t":"offline"}`) and a close reason.
final class RelayTransport: NSObject, Transport, URLSessionWebSocketDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case opened
        case text(String)
        case closed(code: Int, reason: String)
    }

    private var task: URLSessionWebSocketTask?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    private let handler: @Sendable (Event) -> Void
    private var closedOnce = false

    init(handler: @escaping @Sendable (Event) -> Void) {
        self.handler = handler
    }

    func connect(relay: String, machineId: String) {
        let base = relay.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let url = URL(string: "\(base)/c/\(machineId)") else {
            handler(.closed(code: -1, reason: "bad relay URL"))
            return
        }
        log.info("connecting to \(url.absoluteString, privacy: .public)")
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let t = session.webSocketTask(with: request)
        task = t
        t.resume()
        receiveLoop(t)
    }

    func send(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
            if let error { self?.finish(code: -1, reason: error.localizedDescription) }
        }
    }

    func close() {
        task?.cancel(with: .normalClosure, reason: nil)
        finish(code: 1000, reason: "closed")
    }

    func sendLast(_ text: String) {
        guard let task else { return close() }
        // Held until then: whoever used this socket has already let go of it.
        task.send(.string(text)) { _ in self.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + lastWordLimit) { self.close() }
    }

    private func receiveLoop(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                if case .string(let s) = message { self.handler(.text(s)) }
                else if case .data(let d) = message, let s = String(data: d, encoding: .utf8) { self.handler(.text(s)) }
                self.receiveLoop(t)
            case .failure(let error):
                let code = (error as NSError).code
                self.finish(code: code, reason: error.localizedDescription)
            }
        }
    }

    private func finish(code: Int, reason: String) {
        if closedOnce { return }
        log.info("closed code=\(code) reason=\(reason, privacy: .public)")
        closedOnce = true
        // The session holds on to its delegate (this object) until it is told
        // it is finished with; without this every socket ever opened stayed.
        session.finishTasksAndInvalidate()
        handler(.closed(code: code, reason: reason))
    }

    // MARK: URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        log.info("opened")
        handler(.opened)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let text = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        finish(code: closeCode.rawValue, reason: text)
    }
}
