import Foundation

protocol RealtimeAudioStreaming: AnyObject {
    func sendAudio(_ audio: Data)
    func commit()
}

final class RealtimeAudioBuffer: @unchecked Sendable {
    struct AttachResult {
        let didAttach: Bool
        let didSendCommit: Bool

        static let closed = AttachResult(didAttach: false, didSendCommit: false)
    }

    private let lock = NSLock()
    private let maxBufferedBytes: Int
    private var chunks: [Data] = []
    private var bufferedBytes = 0
    private var client: RealtimeAudioStreaming?
    private var isClosed = false
    private var commitRequested = false

    init(maxBufferedSeconds: TimeInterval = 20, bytesPerSecond: Int = 48_000) {
        maxBufferedBytes = max(bytesPerSecond, Int(maxBufferedSeconds * Double(bytesPerSecond)))
    }

    func append(_ audio: Data) {
        guard !audio.isEmpty else { return }

        let targetClient: RealtimeAudioStreaming?
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }

        targetClient = client
        if targetClient == nil {
            chunks.append(audio)
            bufferedBytes += audio.count
            trimToLimit()
        }
        lock.unlock()

        targetClient?.sendAudio(audio)
    }

    func attach(_ client: RealtimeAudioStreaming) -> AttachResult {
        let bufferedChunks: [Data]
        let shouldCommit: Bool

        lock.lock()
        guard !isClosed else {
            lock.unlock()
            return .closed
        }

        self.client = client
        bufferedChunks = chunks
        shouldCommit = commitRequested
        chunks.removeAll(keepingCapacity: false)
        bufferedBytes = 0
        lock.unlock()

        for chunk in bufferedChunks {
            client.sendAudio(chunk)
        }
        if shouldCommit {
            client.commit()
        }

        return AttachResult(didAttach: true, didSendCommit: shouldCommit)
    }

    @discardableResult
    func requestCommit() -> Bool {
        let targetClient: RealtimeAudioStreaming?

        lock.lock()
        if isClosed {
            lock.unlock()
            return false
        }

        commitRequested = true
        targetClient = client
        lock.unlock()

        targetClient?.commit()
        return targetClient != nil
    }

    func close() {
        lock.lock()
        isClosed = true
        client = nil
        chunks.removeAll(keepingCapacity: false)
        bufferedBytes = 0
        commitRequested = false
        lock.unlock()
    }

    private func trimToLimit() {
        while bufferedBytes > maxBufferedBytes, !chunks.isEmpty {
            bufferedBytes -= chunks.removeFirst().count
        }
    }
}
