import Foundation
import Network

/// Tiny HTTP server on 127.0.0.1:47821 so the keyboard can reach the background mic
/// even when a sideload signer stripped the App Group or changed the bundle ID.
final class LocalVoiceServer {
    static let shared = LocalVoiceServer()
    static let port: UInt16 = 47821

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "voicewrite.localserver")
    /// Called on the main queue: (method, path, query) -> JSON body
    var route: ((String, String, [String: String]) -> [String: Any])?
    private(set) var isRunning = false

    func start() { queue.async { [weak self] in self?.startOnQueue() } }

    func restart() {
        queue.async { [weak self] in
            self?.listener?.cancel(); self?.listener = nil
            self?.startOnQueue()
        }
    }

    private func startOnQueue() {
        if let l = listener, l.state == .ready || l.state == .setup { return }
        listener?.cancel(); listener = nil
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredInterfaceType = .loopback
            guard let port = NWEndpoint.Port(rawValue: LocalVoiceServer.port) else { return }
            let l = try NWListener(using: params, on: port)
            l.stateUpdateHandler = { [weak self] st in
                guard let self = self else { return }
                switch st {
                case .ready: self.isRunning = true
                case .failed:
                    self.isRunning = false
                    self.listener?.cancel(); self.listener = nil
                    self.queue.asyncAfter(deadline: .now() + 1) { self.startOnQueue() }
                case .cancelled: self.isRunning = false
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.handle(c) }
            l.start(queue: queue)
            listener = l
        } catch {
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.startOnQueue() }
        }
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self = self, let data = data, let req = String(data: data, encoding: .utf8) else { c.cancel(); return }
            let first = req.components(separatedBy: "\r\n").first ?? ""
            let parts = first.components(separatedBy: " ")
            guard parts.count >= 2 else { c.cancel(); return }
            let method = parts[0].uppercased()
            let comps = URLComponents(string: "http://127.0.0.1" + parts[1])
            let path = comps?.path ?? parts[1]
            var q: [String: String] = [:]
            comps?.queryItems?.forEach { q[$0.name] = $0.value ?? "" }
            DispatchQueue.main.async {
                let body = self.route?(method, path, q) ?? ["ok": false, "alive": true, "error": "starting"]
                let json = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                var out = Data(head.utf8)
                out.append(json)
                self.queue.async {
                    c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
                }
            }
        }
    }
}
