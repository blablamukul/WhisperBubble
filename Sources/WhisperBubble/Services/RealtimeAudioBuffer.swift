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
    private let bytesPerSecond: Int
    private var chunks: [Data] = []
    private var retainedChunks: [Data] = []
    private var bufferedBytes = 0
    private var retainedBytes = 0
    private var client: RealtimeAudioStreaming?
    private var isClosed = false
    private var commitRequested = false

    init(maxBufferedSeconds: TimeInterval = 20, bytesPerSecond: Int = 48_000) {
        self.bytesPerSecond = bytesPerSecond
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

        retainedChunks.append(audio)
        retainedBytes += audio.count
        trimRetainedToLimit()

        targetClient = client
        if targetClient == nil {
            chunks.append(audio)
            bufferedBytes += audio.count
            trimBufferedToLimit()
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

    func detachClient(_ target: RealtimeAudioStreaming? = nil) {
        lock.lock()
        if target == nil || client === target {
            client = nil
        }
        lock.unlock()
    }

    func snapshotAudio() -> Data {
        lock.lock()
        let snapshot = retainedChunks
        lock.unlock()

        var data = Data()
        data.reserveCapacity(snapshot.reduce(0) { $0 + $1.count })
        for chunk in snapshot {
            data.append(chunk)
        }
        return data
    }

    var retainedAudioDuration: TimeInterval {
        lock.lock()
        let bytes = retainedBytes
        lock.unlock()
        return Double(bytes) / Double(bytesPerSecond)
    }

    func close() {
        lock.lock()
        isClosed = true
        client = nil
        chunks.removeAll(keepingCapacity: false)
        retainedChunks.removeAll(keepingCapacity: false)
        bufferedBytes = 0
        retainedBytes = 0
        commitRequested = false
        lock.unlock()
    }

    private func trimBufferedToLimit() {
        while bufferedBytes > maxBufferedBytes, !chunks.isEmpty {
            bufferedBytes -= chunks.removeFirst().count
        }
    }

    private func trimRetainedToLimit() {
        // The replay buffer is capped because it is only meant to bridge a
        // cold-connect/retry window. The retained buffer is intentionally not
        // capped: offline fallback needs the whole utterance, including long
        // dictations, until completion succeeds or the session closes.
    }
}
