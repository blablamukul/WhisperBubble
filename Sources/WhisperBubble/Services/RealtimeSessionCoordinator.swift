import Foundation

protocol AudioCapturing: AnyObject, Sendable {
    func start(
        onChunk: @escaping (Data) -> Void,
        onLevel: @escaping (Double) -> Void,
        onError: ((Error) -> Void)?
    ) throws
    func stop()
}

extension AudioCaptureService: AudioCapturing {}

protocol RealtimeSessionClient: RealtimeAudioStreaming, AnyObject, Sendable {
    var onDelta: ((String) -> Void)? { get set }
    var onCompleted: ((String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }

    func connect() async throws
    func disconnect()
    func ping()
}

extension RealtimeWhisperClient: RealtimeSessionClient {}

protocol FallbackTranscribing: Sendable {
    func transcribe(
        pcm16Mono24k audio: Data,
        languageCode: String?
    ) async throws -> String
}

@MainActor
protocol RealtimeSessionCoordinatorDelegate: AnyObject {
    var prewarmConnectionEnabled: Bool { get }
    var handsFreeSilenceDuration: Double { get }
    var handsFreeSilenceThreshold: Double { get }

    func realtimeCurrentConfig() -> CodexProxyConfig
    func realtimeCurrentLanguageCode() -> String?
    func realtimeSetMode(_ mode: BubbleMode)
    func realtimeDidUpdateLevel(_ level: Double)
    func realtimeDidReceiveDelta(_ delta: String)
    func realtimeDidComplete(_ text: String, source: TranscriptionCompletionSource)
    func realtimeDidFail(_ message: String)
    func realtimeDidChangeHandsFreeListening(_ isListening: Bool)
    func realtimeShouldStopHandsFreeDictation()
}

@MainActor
final class RealtimeSessionCoordinator {
    typealias ClientFactory = (CodexProxyConfig, String?) -> any RealtimeSessionClient

    private weak var delegate: RealtimeSessionCoordinatorDelegate?
    private let audioCapture: any AudioCapturing
    private let fallbackTranscriptionService: any FallbackTranscribing
    private let clientFactory: ClientFactory
    private let retryDelayNanoseconds: UInt64
    private let completionFallbackDelayOverride: TimeInterval?

    private var realtimeClient: (any RealtimeSessionClient)?
    private var realtimeAudioBuffer: RealtimeAudioBuffer?
    private var realtimeConnectionTask: Task<Void, Never>?
    private var prewarmingRealtimeClient: (any RealtimeSessionClient)?
    private var prewarmedRealtimeClient: (any RealtimeSessionClient)?
    private var prewarmTask: Task<Void, Never>?
    private var prewarmKeepAliveTask: Task<Void, Never>?
    private var prewarmIdentity: String?
    private var fallbackTranscriptionTask: Task<Void, Never>?
    private var realtimeUnavailableReason: String?
    private var isPushActive = false
    private var isDedicatedAsk = false
    private var isHandsFreeListening = false
    private var handsFreeReceivedTranscriptDelta = false
    private var handsFreeSilenceStartedAt: Date?
    private var finishTimer: Timer?
    private var hasStartedCompletion = false

    init(
        delegate: RealtimeSessionCoordinatorDelegate,
        audioCapture: any AudioCapturing = AudioCaptureService(),
        fallbackTranscriptionService: any FallbackTranscribing = FallbackTranscriptionService(),
        clientFactory: @escaping ClientFactory = { config, languageCode in
            RealtimeWhisperClient(config: config, languageCode: languageCode)
        },
        retryDelayNanoseconds: UInt64 = 600_000_000,
        completionFallbackDelayOverride: TimeInterval? = nil
    ) {
        self.delegate = delegate
        self.audioCapture = audioCapture
        self.fallbackTranscriptionService = fallbackTranscriptionService
        self.clientFactory = clientFactory
        self.retryDelayNanoseconds = retryDelayNanoseconds
        self.completionFallbackDelayOverride = completionFallbackDelayOverride
    }

    var isActive: Bool {
        isPushActive
    }

    var hasRealtimeUnavailableReason: Bool {
        realtimeUnavailableReason != nil
    }

    func begin(dedicatedAsk: Bool, locked: Bool) throws {
        guard !isPushActive else { return }

        finishTimer?.invalidate()
        resetStreaming()

        isPushActive = true
        isDedicatedAsk = dedicatedAsk
        isHandsFreeListening = locked
        handsFreeReceivedTranscriptDelta = false
        handsFreeSilenceStartedAt = nil
        hasStartedCompletion = false
        delegate?.realtimeDidChangeHandsFreeListening(locked)

        let audioBuffer = RealtimeAudioBuffer()
        realtimeAudioBuffer = audioBuffer

        do {
            try audioCapture.start(
                onChunk: { [weak audioBuffer] data in
                    audioBuffer?.append(data)
                },
                onLevel: { [weak self] newLevel in
                    Task { @MainActor in
                        guard let self else { return }
                        self.delegate?.realtimeDidUpdateLevel(newLevel)
                        self.handleHandsFreeLevel(newLevel)
                    }
                },
                onError: { [weak self] error in
                    Task { @MainActor in
                        self?.delegate?.realtimeDidFail(error.localizedDescription)
                    }
                }
            )
        } catch {
            isPushActive = false
            delegate?.realtimeDidChangeHandsFreeListening(false)
            resetStreaming()
            throw error
        }

        delegate?.realtimeSetMode(dedicatedAsk ? .askListening : .listening)
        startRealtimeConnection(audioBuffer: audioBuffer, attempt: 0)
    }

    func end() {
        guard isPushActive else { return }
        isPushActive = false
        isHandsFreeListening = false
        delegate?.realtimeDidChangeHandsFreeListening(false)
        handsFreeSilenceStartedAt = nil
        audioCapture.stop()
        delegate?.realtimeSetMode(.finishing)

        if realtimeClient == nil, realtimeUnavailableReason != nil {
            beginFallbackTranscription(reason: realtimeUnavailableReason ?? "Realtime transcription is unavailable.")
        } else if realtimeAudioBuffer?.requestCommit() == true {
            scheduleTranscriptCompletionFallback()
        }
    }

    func cancel() {
        finishTimer?.invalidate()
        finishTimer = nil
        audioCapture.stop()
        resetStreaming()
        isPushActive = false
        isDedicatedAsk = false
        isHandsFreeListening = false
        handsFreeReceivedTranscriptDelta = false
        handsFreeSilenceStartedAt = nil
        delegate?.realtimeDidChangeHandsFreeListening(false)
    }

    func shutdown() {
        audioCapture.stop()
        cancel()
        clearPrewarm()
    }

    func stopAudio() {
        audioCapture.stop()
    }

    func resetStreaming() {
        finishTimer?.invalidate()
        finishTimer = nil
        realtimeAudioBuffer?.close()
        realtimeAudioBuffer = nil
        realtimeConnectionTask?.cancel()
        realtimeConnectionTask = nil
        fallbackTranscriptionTask?.cancel()
        fallbackTranscriptionTask = nil
        realtimeClient?.disconnect()
        realtimeClient = nil
        realtimeUnavailableReason = nil
        hasStartedCompletion = false
    }

    func ensurePrewarmed() {
        guard let delegate,
              delegate.prewarmConnectionEnabled,
              !isPushActive
        else {
            return
        }

        let currentConfig = delegate.realtimeCurrentConfig()
        let languageCode = delegate.realtimeCurrentLanguageCode()
        let identity = Self.realtimePrewarmIdentity(config: currentConfig, languageCode: languageCode)
        if prewarmIdentity == identity,
           prewarmedRealtimeClient != nil || prewarmTask != nil {
            return
        }

        clearPrewarm()
        prewarmIdentity = identity
        let client = clientFactory(currentConfig, languageCode)
        prewarmingRealtimeClient = client
        client.onError = { [weak self, weak client] _ in
            Task { @MainActor in
                guard let self, let client else { return }
                guard self.prewarmingRealtimeClient === client || self.prewarmedRealtimeClient === client else {
                    return
                }
                self.clearPrewarm()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    self.ensurePrewarmed()
                }
            }
        }

        prewarmTask = Task { [weak self, client, identity] in
            do {
                try await client.connect()
                await MainActor.run {
                    guard let self,
                          !Task.isCancelled,
                          self.delegate?.prewarmConnectionEnabled == true,
                          !self.isPushActive,
                          self.prewarmIdentity == identity,
                          self.prewarmingRealtimeClient === client
                    else {
                        client.disconnect()
                        return
                    }

                    self.prewarmingRealtimeClient = nil
                    self.prewarmedRealtimeClient = client
                    self.prewarmTask = nil
                    self.startRealtimePrewarmKeepAlive(client: client, identity: identity)
                }
            } catch {
                client.disconnect()
                await MainActor.run {
                    guard let self,
                          self.prewarmIdentity == identity,
                          self.prewarmingRealtimeClient === client
                    else {
                        return
                    }
                    self.prewarmingRealtimeClient = nil
                    self.prewarmTask = nil
                    self.prewarmIdentity = nil
                    MetricsStore.shared.increment(MetricKey.realtimeConnectFailure)
                }
            }
        }
    }

    func clearPrewarm() {
        prewarmTask?.cancel()
        prewarmTask = nil
        prewarmKeepAliveTask?.cancel()
        prewarmKeepAliveTask = nil
        prewarmingRealtimeClient?.disconnect()
        prewarmingRealtimeClient = nil
        prewarmedRealtimeClient?.disconnect()
        prewarmedRealtimeClient = nil
        prewarmIdentity = nil
    }

    private func startRealtimeConnection(audioBuffer: RealtimeAudioBuffer, attempt: Int) {
        guard let delegate else { return }

        let warmedClient = attempt == 0 ? takePrewarmedRealtimeClient() : nil
        let client = warmedClient ?? clientFactory(
            delegate.realtimeCurrentConfig(),
            delegate.realtimeCurrentLanguageCode()
        )
        realtimeClient = client

        client.onDelta = { [weak self, weak client] delta in
            Task { @MainActor in
                guard let self, let client, self.realtimeClient === client else { return }
                self.appendTranscriptDelta(delta)
            }
        }

        client.onCompleted = { [weak self, weak client] text in
            Task { @MainActor in
                guard let self, let client, self.realtimeClient === client else { return }
                self.deliverCompletion(text, source: .realtimeFinal)
            }
        }

        client.onError = { [weak self, weak client, weak audioBuffer] message in
            Task { @MainActor in
                guard let self, let client, let audioBuffer else { return }
                self.handleRealtimeStreamError(message, client: client, audioBuffer: audioBuffer)
            }
        }

        realtimeConnectionTask?.cancel()
        if warmedClient != nil {
            MetricsStore.shared.record(MetricKey.realtimeConnectMilliseconds, value: 0)
            let attachResult = audioBuffer.attach(client)
            if attachResult.didAttach {
                delegate.realtimeSetMode(isPushActive ? (isDedicatedAsk ? .askListening : .listening) : .finishing)
                if attachResult.didSendCommit {
                    scheduleTranscriptCompletionFallback()
                }
            } else {
                client.disconnect()
                realtimeClient = nil
                startRealtimeConnection(audioBuffer: audioBuffer, attempt: 1)
            }
            return
        }

        realtimeConnectionTask = Task { [weak self, audioBuffer, client] in
            let connectStartedAt = Date()
            do {
                try await client.connect()
                MetricsStore.shared.record(
                    MetricKey.realtimeConnectMilliseconds,
                    value: Date().timeIntervalSince(connectStartedAt) * 1_000
                )
                let attachResult = await MainActor.run { () -> RealtimeAudioBuffer.AttachResult in
                    guard let self,
                          self.realtimeAudioBuffer === audioBuffer,
                          self.realtimeClient === client
                    else {
                        return .closed
                    }

                    let result = audioBuffer.attach(client)
                    if result.didAttach {
                        self.delegate?.realtimeSetMode(self.isPushActive ? (self.isDedicatedAsk ? .askListening : .listening) : .finishing)
                        if result.didSendCommit {
                            self.scheduleTranscriptCompletionFallback()
                        }
                    }
                    self.realtimeConnectionTask = nil
                    return result
                }

                if !attachResult.didAttach {
                    client.disconnect()
                }
            } catch {
                await MainActor.run {
                    self?.handleRealtimeConnectFailure(
                        error,
                        attempt: attempt,
                        client: client,
                        audioBuffer: audioBuffer
                    )
                }
            }
        }
    }

    private func handleRealtimeConnectFailure(
        _ error: Error,
        attempt: Int,
        client: any RealtimeSessionClient,
        audioBuffer: RealtimeAudioBuffer
    ) {
        guard realtimeAudioBuffer === audioBuffer,
              realtimeClient === client
        else {
            return
        }

        realtimeConnectionTask = nil
        client.disconnect()
        realtimeClient = nil
        MetricsStore.shared.increment(MetricKey.realtimeConnectFailure)

        if attempt == 0 {
            MetricsStore.shared.increment(MetricKey.realtimeRetry)
            delegate?.realtimeSetMode(.reconnecting)
            realtimeConnectionTask = Task { [weak self, audioBuffer] in
                try? await Task.sleep(nanoseconds: self?.retryDelayNanoseconds ?? 600_000_000)
                await MainActor.run {
                    guard let self,
                          self.realtimeAudioBuffer === audioBuffer,
                          !Task.isCancelled
                    else {
                        return
                    }
                    self.startRealtimeConnection(audioBuffer: audioBuffer, attempt: 1)
                }
            }
            return
        }

        realtimeUnavailableReason = error.localizedDescription
        if isPushActive {
            delegate?.realtimeSetMode(.offlineListening)
        } else {
            beginFallbackTranscription(reason: error.localizedDescription)
        }
    }

    private func handleRealtimeStreamError(
        _ message: String,
        client: any RealtimeSessionClient,
        audioBuffer: RealtimeAudioBuffer
    ) {
        guard realtimeAudioBuffer === audioBuffer,
              realtimeClient === client,
              realtimeConnectionTask == nil,
              !hasStartedCompletion
        else {
            return
        }

        client.disconnect()
        audioBuffer.detachClient(client)
        realtimeClient = nil
        realtimeUnavailableReason = message

        if isPushActive {
            delegate?.realtimeSetMode(.offlineListening)
        } else {
            beginFallbackTranscription(reason: message)
        }
    }

    private func beginFallbackTranscription(reason: String) {
        guard fallbackTranscriptionTask == nil,
              !hasStartedCompletion
        else {
            return
        }

        realtimeConnectionTask?.cancel()
        realtimeConnectionTask = nil
        realtimeClient?.disconnect()
        realtimeClient = nil
        audioCapture.stop()
        isPushActive = false
        isHandsFreeListening = false
        delegate?.realtimeDidChangeHandsFreeListening(false)

        guard let audioBuffer = realtimeAudioBuffer else {
            delegate?.realtimeDidFail(reason)
            return
        }

        let audio = audioBuffer.snapshotAudio()
        guard !audio.isEmpty else {
            delegate?.realtimeDidFail(reason)
            return
        }

        MetricsStore.shared.increment(MetricKey.fallbackTranscriberUse)
        delegate?.realtimeSetMode(.offlineTranscribing)
        fallbackTranscriptionTask = Task { [weak self, audio] in
            guard let self else { return }
            do {
                let text = try await self.fallbackTranscriptionService.transcribe(
                    pcm16Mono24k: audio,
                    languageCode: await MainActor.run { self.delegate?.realtimeCurrentLanguageCode() }
                )
                await MainActor.run {
                    self.fallbackTranscriptionTask = nil
                    self.deliverCompletion(text, source: .offlineFallback)
                }
            } catch {
                await MainActor.run {
                    self.fallbackTranscriptionTask = nil
                    self.delegate?.realtimeDidFail("\(reason) Offline transcription failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func appendTranscriptDelta(_ delta: String) {
        if !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            handsFreeReceivedTranscriptDelta = true
        }
        delegate?.realtimeDidReceiveDelta(delta)
    }

    private func handleHandsFreeLevel(_ newLevel: Double) {
        guard isPushActive,
              isHandsFreeListening,
              handsFreeReceivedTranscriptDelta,
              let delegate
        else {
            handsFreeSilenceStartedAt = nil
            return
        }

        if newLevel <= delegate.handsFreeSilenceThreshold {
            let now = Date()
            if let startedAt = handsFreeSilenceStartedAt {
                if now.timeIntervalSince(startedAt) >= delegate.handsFreeSilenceDuration {
                    delegate.realtimeShouldStopHandsFreeDictation()
                }
            } else {
                handsFreeSilenceStartedAt = now
            }
        } else {
            handsFreeSilenceStartedAt = nil
        }
    }

    private func deliverCompletion(_ text: String, source: TranscriptionCompletionSource) {
        if source != .previewFallback {
            finishTimer?.invalidate()
            finishTimer = nil
        }
        hasStartedCompletion = true
        delegate?.realtimeDidComplete(text, source: source)
    }

    private func scheduleTranscriptCompletionFallback() {
        finishTimer?.invalidate()
        let delay = completionFallbackDelayOverride
            ?? TranscriptionCompletionFallback.timeout(
                forAudioDuration: realtimeAudioBuffer?.retainedAudioDuration ?? 0
            )
        finishTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                MetricsStore.shared.increment(MetricKey.fallbackTimerFire)
                guard let self else { return }
                let fallbackTranscript = self.currentTranscriptForFallback()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !fallbackTranscript.isEmpty else {
                    self.finishTimer = nil
                    return
                }
                self.deliverCompletion(fallbackTranscript, source: .previewFallback)
            }
        }
    }

    private func currentTranscriptForFallback() -> String {
        guard let delegate = delegate as? RealtimeSessionTranscriptProviding else {
            return ""
        }
        return delegate.realtimeCurrentTranscript()
    }

    private func takePrewarmedRealtimeClient() -> (any RealtimeSessionClient)? {
        guard let delegate else { return nil }

        let currentConfig = delegate.realtimeCurrentConfig()
        let identity = Self.realtimePrewarmIdentity(
            config: currentConfig,
            languageCode: delegate.realtimeCurrentLanguageCode()
        )
        guard delegate.prewarmConnectionEnabled,
              prewarmIdentity == identity,
              let client = prewarmedRealtimeClient
        else {
            clearPrewarm()
            return nil
        }

        prewarmKeepAliveTask?.cancel()
        prewarmKeepAliveTask = nil
        prewarmedRealtimeClient = nil
        prewarmIdentity = nil
        return client
    }

    private func startRealtimePrewarmKeepAlive(client: any RealtimeSessionClient, identity: String) {
        prewarmKeepAliveTask?.cancel()
        prewarmKeepAliveTask = Task { [weak self, weak client] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                let shouldPing = await MainActor.run { () -> Bool in
                    guard let self,
                          let client,
                          self.prewarmedRealtimeClient === client,
                          self.prewarmIdentity == identity,
                          self.delegate?.prewarmConnectionEnabled == true,
                          !self.isPushActive
                    else {
                        return false
                    }
                    return true
                }
                guard shouldPing, let client else { break }
                client.ping()
            }
        }
    }

    private static func realtimePrewarmIdentity(
        config: CodexProxyConfig,
        languageCode: String?
    ) -> String {
        [
            config.realtimeURL.absoluteString,
            config.apiKey ?? "",
            languageCode ?? ""
        ].joined(separator: "\u{1F}")
    }
}

/// PRD-facing name for the per-push-to-talk dictation session abstraction.
///
/// The implementation keeps its historical coordinator filename while the model
/// holds this as `currentSession`, making the session lifecycle explicit without
/// churning the tested implementation name.
typealias DictationSession = RealtimeSessionCoordinator

@MainActor
protocol RealtimeSessionTranscriptProviding: AnyObject {
    func realtimeCurrentTranscript() -> String
}
