@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

struct FallbackTranscriptionService: FallbackTranscribing {
    func transcribe(
        pcm16Mono24k audio: Data,
        languageCode: String?
    ) async throws -> String {
        guard !audio.isEmpty else {
            throw FallbackTranscriptionError.noAudio
        }

        let status = await speechAuthorizationStatus()
        guard status == .authorized else {
            throw FallbackTranscriptionError.permissionDenied
        }

        let recognizer = SFSpeechRecognizer(locale: locale(languageCode: languageCode))
            ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            throw FallbackTranscriptionError.unavailable
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw FallbackTranscriptionError.onDeviceUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = true

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let box = SpeechRecognitionContinuationBox(continuation)
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        box.resume(throwing: error)
                        return
                    }

                    guard let result, result.isFinal else { return }
                    let transcript = result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if transcript.isEmpty {
                        box.resume(throwing: FallbackTranscriptionError.noSpeech)
                    } else {
                        box.resume(returning: transcript)
                    }
                }

                do {
                    request.append(try pcmBuffer(from: audio))
                    request.endAudio()
                } catch {
                    task.cancel()
                    box.resume(throwing: error)
                }
            }
        } onCancel: {
            request.endAudio()
        }
    }

    private func speechAuthorizationStatus() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }

        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func locale(languageCode: String?) -> Locale {
        guard let languageCode,
              !languageCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return Locale.current
        }
        return Locale(identifier: languageCode)
    }

    private func pcmBuffer(from audio: Data) throws -> AVAudioPCMBuffer {
        let bytesPerFrame = MemoryLayout<Int16>.size
        let frameCount = audio.count / bytesPerFrame
        guard frameCount > 0 else {
            throw FallbackTranscriptionError.noAudio
        }

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 24_000,
            channels: 1,
            interleaved: true
        ),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(frameCount)
            )
        else {
            throw FallbackTranscriptionError.invalidAudio
        }

        buffer.frameLength = AVAudioFrameCount(frameCount)
        let audioBuffer = buffer.mutableAudioBufferList.pointee.mBuffers
        guard let destination = audioBuffer.mData else {
            throw FallbackTranscriptionError.invalidAudio
        }

        audio.withUnsafeBytes { source in
            if let baseAddress = source.baseAddress {
                memcpy(destination, baseAddress, frameCount * bytesPerFrame)
            }
        }
        buffer.mutableAudioBufferList.pointee.mBuffers.mDataByteSize = UInt32(frameCount * bytesPerFrame)
        return buffer
    }
}

enum FallbackTranscriptionError: LocalizedError {
    case noAudio
    case noSpeech
    case permissionDenied
    case unavailable
    case onDeviceUnavailable
    case invalidAudio

    var errorDescription: String? {
        switch self {
        case .noAudio:
            "No offline audio was captured."
        case .noSpeech:
            "No speech detected offline."
        case .permissionDenied:
            "Speech Recognition permission is needed for offline transcription."
        case .unavailable:
            "Speech Recognition is not available right now."
        case .onDeviceUnavailable:
            "On-device Speech Recognition is not available for this language."
        case .invalidAudio:
            "Captured audio could not be prepared for offline transcription."
        }
    }
}

private final class SpeechRecognitionContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    init(_ continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: String) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}
