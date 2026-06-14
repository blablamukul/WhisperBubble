import Foundation
import Network

enum ProxyHealthService {
    static func check(config: CodexProxyConfig) async -> Bool {
        guard let host = config.baseURL.host(percentEncoded: false) else {
            return false
        }

        let port = UInt16(config.baseURL.port ?? defaultPort(for: config.baseURL.scheme))
        guard port > 0 else {
            return false
        }

        let connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!,
            using: .tcp
        )
        let probe = HealthProbe(connection: connection)

        return await withCheckedContinuation { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    probe.finish(true, continuation: continuation)
                case .failed, .cancelled:
                    probe.finish(false, continuation: continuation)
                default:
                    break
                }
            }

            connection.start(queue: .global(qos: .utility))

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) {
                probe.finish(false, continuation: continuation)
            }
        }
    }

    private static func defaultPort(for scheme: String?) -> Int {
        switch scheme?.lowercased() {
        case "https", "wss":
            443
        case "http", "ws":
            80
        default:
            0
        }
    }
}

private final class HealthProbe: @unchecked Sendable {
    private let connection: NWConnection
    private let lock = NSLock()
    private var didFinish = false

    init(connection: NWConnection) {
        self.connection = connection
    }

    func finish(_ result: Bool, continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        lock.unlock()

        connection.cancel()
        continuation.resume(returning: result)
    }
}
