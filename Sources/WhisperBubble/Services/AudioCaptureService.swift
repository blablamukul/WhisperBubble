@preconcurrency import AVFoundation
import Foundation

final class AudioCaptureService: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "WhisperBubble.audio.capture")
    private var converter: AVAudioConverter?
    private var outputFormat: AVAudioFormat?
    private var onChunk: ((Data) -> Void)?
    private var onLevel: ((Double) -> Void)?
    private var onError: ((Error) -> Void)?
    private var configurationObserver: NSObjectProtocol?

    static func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    continuation.resume(returning: allowed)
                }
            }
        default:
            return false
        }
    }

    func start(
        onChunk: @escaping (Data) -> Void,
        onLevel: @escaping (Double) -> Void,
        onError: ((Error) -> Void)? = nil
    ) throws {
        self.onChunk = onChunk
        self.onLevel = onLevel
        self.onError = onError

        try installTapAndStartEngine()
        observeConfigurationChanges()
    }

    private func installTapAndStartEngine() throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0,
              inputFormat.sampleRate > 0
        else {
            throw AudioCaptureServiceError.noMicrophoneAvailable
        }

        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 24000,
            channels: 1,
            interleaved: true
        )!

        outputFormat = targetFormat
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureServiceError.unsupportedInputFormat
        }
        self.converter = converter

        input.removeTap(onBus: 0)
        let service = self
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            service.queue.async {
                service.process(buffer)
            }
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }
        if engine.isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        converter?.reset()
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        onLevel?(level(from: buffer))

        guard let converter, let outputFormat else { return }

        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 128
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: frameCapacity) else {
            return
        }

        let provider = ConverterInput(buffer: buffer)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            guard let inputBuffer = provider.take() else {
                status.pointee = .noDataNow
                return nil
            }
            status.pointee = .haveData
            return inputBuffer
        }

        guard error == nil, output.frameLength > 0 else { return }

        let audioBuffer = output.audioBufferList.pointee.mBuffers
        guard let dataPointer = audioBuffer.mData else { return }
        let data = Data(bytes: dataPointer, count: Int(audioBuffer.mDataByteSize))
        if !data.isEmpty {
            onChunk?(data)
        }
    }

    private func observeConfigurationChanges() {
        guard configurationObserver == nil else { return }
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.restartAfterConfigurationChange()
        }
    }

    private func restartAfterConfigurationChange() {
        queue.async { [weak self] in
            guard let self, self.engine.isRunning else { return }
            do {
                self.engine.inputNode.removeTap(onBus: 0)
                self.engine.stop()
                self.converter?.reset()
                try self.installTapAndStartEngine()
            } catch {
                self.onError?(error)
            }
        }
    }

    private func level(from buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?.pointee else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }

        var sum: Float = 0
        for index in 0..<count {
            let sample = channel[index]
            sum += sample * sample
        }

        let rms = sqrt(sum / Float(count))
        return min(1, max(0, Double(rms) * 14))
    }
}

enum AudioCaptureServiceError: LocalizedError, Equatable {
    case noMicrophoneAvailable
    case unsupportedInputFormat

    var errorDescription: String? {
        switch self {
        case .noMicrophoneAvailable:
            "No microphone available."
        case .unsupportedInputFormat:
            "The selected microphone format is not supported."
        }
    }
}

private final class ConverterInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}
