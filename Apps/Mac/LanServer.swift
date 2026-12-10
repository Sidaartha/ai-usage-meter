import Foundation
import Network
import AIUsageCore

final class LanServer {
    private let queue = DispatchQueue(label: "aiusage.lan")
    private let lock = NSLock()
    private var listener: NWListener?
    private var token = ""
    private var snapshot = Data(#"{"updated_at":0,"providers":[]}"#.utf8)

    var onAuthorizedFetch: () -> Void = {}
    var onState: (String) -> Void = { _ in }

    func update(token: String, snapshot: Data) {
        lock.lock()
        self.token = token
        self.snapshot = snapshot
        lock.unlock()
    }

    func start(port: UInt16, serviceName: String, host: String) {
        stop()
        do {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                onState("Port \(port) is invalid")
                return
            }
            let listener = try NWListener(using: .tcp, on: nwPort)
            let record = NWTXTRecord(["host": host, "port": String(port)])
            listener.service = NWListener.Service(name: serviceName, type: "_aiusage._tcp", txtRecord: record)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.onState("Advertising \(host):\(port)")
                case .failed(let error):
                    self.onState(error.localizedDescription)
                case .waiting(let error):
                    self.onState(error.localizedDescription)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onState("Could not listen on port \(port)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = HTTPMessage.parseRequest(buffer) {
                self.lock.lock()
                let token = self.token
                let snapshot = self.snapshot
                self.lock.unlock()
                let response = HTTPMessage.usageResponse(request: request, token: token, snapshot: snapshot)
                if request.method == "GET", request.path == "/usage.json",
                   pairingTokensMatch(presented: HTTPMessage.bearerToken(from: request.headers) ?? "", expected: token) {
                    self.onAuthorizedFetch()
                }
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            if buffer.count > 65_536 || isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receive(connection, buffer: buffer)
        }
    }
}

enum LocalHost {
    static var bonjourHost: String {
        var name = ProcessInfo.processInfo.hostName
        if !name.contains(".") {
            name += ".local"
        }
        return name
    }

    static var serviceName: String {
        var name = ProcessInfo.processInfo.hostName
        if name.hasSuffix(".local") {
            name.removeLast(".local".count)
        }
        if name.isEmpty { name = "AI Usage" }
        return String(name.prefix(63))
    }
}
