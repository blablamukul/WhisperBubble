import Foundation
import Network
import OSLog

private let appBridgePort: UInt16 = 17654
private let ioQueue = DispatchQueue(label: "com.mukul.WhisperBubble.chrome-host.io")
private let connectionQueue = DispatchQueue(label: "com.mukul.WhisperBubble.chrome-host.connection")
private let chromeHostLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "ChromeHost"
)

final class ChromeHostRelay: @unchecked Sendable {
    private var appConnection: NWConnection?
    private var appBridgeReady = false
    private var reconnectTimer: DispatchSourceTimer?

    func start() {
        connectToApp()
        ioQueue.async { [weak self] in
            self?.readChromeMessages()
        }
        RunLoop.main.run()
    }

    private func connectToApp() {
        guard appConnection == nil else { return }

        let connection = NWConnection(
            host: "127.0.0.1",
            port: NWEndpoint.Port(rawValue: appBridgePort)!,
            using: .tcp
        )
        appConnection = connection
        appBridgeReady = false
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            chromeHostLogger.notice("App bridge connection state=\(String(describing: state), privacy: .public)")
            if case .ready = state {
                self.appBridgeReady = true
                self.reconnectTimer?.cancel()
                self.reconnectTimer = nil
            } else if case .waiting = state {
                self.disconnectFromApp(connection)
            } else if case .failed = state {
                self.disconnectFromApp(connection)
            } else if case .cancelled = state {
                self.disconnectFromApp(connection)
            }
        }
        connection.start(queue: connectionQueue)
        receiveAppLength(from: connection)
    }

    private func readChromeMessages() {
        while let message = readChromeMessage() {
            handleChromeMessage(message)
        }
        Foundation.exit(0)
    }

    private func handleChromeMessage(_ message: [String: Any]) {
        let type = message["type"] as? String ?? ""
        if type == "hello" {
            connectToApp()
            writeChromeMessage([
                "id": message["id"] as? String ?? UUID().uuidString,
                "type": "host_ready",
                "protocol_version": 1,
                "status": appBridgeReady ? "ready" : "app_bridge_connecting"
            ])
            return
        }

        connectToApp()
        guard let appConnection, appBridgeReady else {
            writeChromeMessage([
                "id": message["id"] as? String ?? UUID().uuidString,
                "type": "error",
                "reason": "WhisperBubble app bridge is not connected."
            ])
            return
        }

        send(message, to: appConnection)
    }

    private func receiveAppLength(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.disconnectFromApp(connection)
                return
            }
            guard let data, data.count == 4 else {
                self.receiveAppLength(from: connection)
                return
            }
            let lengthBytes = Array(data)
            let length = Int(
                UInt32(lengthBytes[0])
                | UInt32(lengthBytes[1]) << 8
                | UInt32(lengthBytes[2]) << 16
                | UInt32(lengthBytes[3]) << 24
            )
            self.receiveAppBody(length: length, from: connection)
        }
    }

    private func receiveAppBody(length: Int, from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            defer {
                if !isComplete && error == nil {
                    self.receiveAppLength(from: connection)
                }
            }
            guard let data, data.count == length,
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                return
            }
            self.writeChromeMessage(message)
        }
    }

    private func disconnectFromApp(_ connection: NWConnection? = nil) {
        if let connection, let appConnection, connection !== appConnection {
            return
        }
        let connectionToCancel = appConnection
        appConnection = nil
        appBridgeReady = false
        connectionToCancel?.cancel()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard reconnectTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: connectionQueue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.connectToApp()
        }
        reconnectTimer = timer
        timer.resume()
    }

    private func send(_ message: [String: Any], to connection: NWConnection) {
        guard let frame = try? frame(message) else { return }
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func readChromeMessage() -> [String: Any]? {
        let lengthData = FileHandle.standardInput.readData(ofLength: 4)
        guard lengthData.count == 4 else { return nil }

        let lengthBytes = Array(lengthData)
        let length = Int(
            UInt32(lengthBytes[0])
            | UInt32(lengthBytes[1]) << 8
            | UInt32(lengthBytes[2]) << 16
            | UInt32(lengthBytes[3]) << 24
        )
        guard length > 0 else { return nil }

        let body = FileHandle.standardInput.readData(ofLength: length)
        guard body.count == length,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        else {
            writeChromeMessage([
                "type": "error",
                "reason": "Invalid native messaging frame."
            ])
            return nil
        }
        return object
    }

    private func writeChromeMessage(_ message: [String: Any]) {
        guard let frame = try? frame(message) else { return }
        FileHandle.standardOutput.write(frame)
    }

    private func frame(_ message: [String: Any]) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: message)
        var length = UInt32(body.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(body)
        return frame
    }
}

@main
struct WhisperBubbleChromeHost {
    static func main() {
        let relay = ChromeHostRelay()
        relay.start()
    }
}
