import Foundation
import XCTest
@testable import WhisperBubble

final class RealtimeAudioBufferTests: XCTestCase {
    func testBuffersAudioUntilClientAttachesAndFlushesInOrder() {
        let buffer = RealtimeAudioBuffer()
        let first = Data([0x01, 0x02])
        let second = Data([0x03, 0x04])
        let third = Data([0x05, 0x06])

        buffer.append(first)
        buffer.append(second)

        let client = RecordingRealtimeAudioClient()
        let result = buffer.attach(client)

        XCTAssertTrue(result.didAttach)
        XCTAssertFalse(result.didSendCommit)
        XCTAssertEqual(client.events, [.audio(first), .audio(second)])

        buffer.append(third)

        XCTAssertEqual(client.events, [.audio(first), .audio(second), .audio(third)])
    }

    func testReleaseBeforeAttachCommitsAfterBufferedAudio() {
        let buffer = RealtimeAudioBuffer()
        let audio = Data([0x0A])

        buffer.append(audio)
        XCTAssertFalse(buffer.requestCommit())

        let client = RecordingRealtimeAudioClient()
        let result = buffer.attach(client)

        XCTAssertTrue(result.didAttach)
        XCTAssertTrue(result.didSendCommit)
        XCTAssertEqual(client.events, [.audio(audio), .commit])
    }

    func testRetryBeforeAttachReplaysBufferedAudioAndPendingCommitToSecondClient() {
        let buffer = RealtimeAudioBuffer()
        let first = Data([0x01])
        let second = Data([0x02])

        buffer.append(first)
        XCTAssertFalse(buffer.requestCommit())
        buffer.append(second)

        let retryClient = RecordingRealtimeAudioClient()
        let result = buffer.attach(retryClient)

        XCTAssertTrue(result.didAttach)
        XCTAssertTrue(result.didSendCommit)
        XCTAssertEqual(retryClient.events, [.audio(first), .audio(second), .commit])
    }

    func testSnapshotSurvivesAttachForOfflineFallback() {
        let buffer = RealtimeAudioBuffer()
        let first = Data([0x01, 0x02])
        let second = Data([0x03])

        buffer.append(first)
        let client = RecordingRealtimeAudioClient()
        XCTAssertTrue(buffer.attach(client).didAttach)
        buffer.append(second)

        XCTAssertEqual(buffer.snapshotAudio(), first + second)
        XCTAssertGreaterThan(buffer.retainedAudioDuration, 0)
    }

    func testRetainedFallbackAudioIsNotTrimmedByReplayLimit() {
        let buffer = RealtimeAudioBuffer(maxBufferedSeconds: 1, bytesPerSecond: 1)
        let first = Data([0x01])
        let second = Data([0x02])
        let third = Data([0x03])

        buffer.append(first)
        buffer.append(second)
        buffer.append(third)

        let client = RecordingRealtimeAudioClient()
        _ = buffer.attach(client)

        XCTAssertEqual(client.events, [.audio(third)])
        XCTAssertEqual(buffer.snapshotAudio(), first + second + third)
        XCTAssertEqual(buffer.retainedAudioDuration, 3)
    }

    func testCloseDropsBufferedAudioAndPreventsAttach() {
        let buffer = RealtimeAudioBuffer()
        buffer.append(Data([0x0B]))
        buffer.close()

        let client = RecordingRealtimeAudioClient()
        let result = buffer.attach(client)

        XCTAssertFalse(result.didAttach)
        XCTAssertFalse(result.didSendCommit)
        XCTAssertFalse(buffer.requestCommit())
        XCTAssertTrue(buffer.snapshotAudio().isEmpty)
        XCTAssertTrue(client.events.isEmpty)
    }
}

private final class RecordingRealtimeAudioClient: RealtimeAudioStreaming {
    enum Event: Equatable {
        case audio(Data)
        case commit
    }

    private(set) var events: [Event] = []

    func sendAudio(_ audio: Data) {
        events.append(.audio(audio))
    }

    func commit() {
        events.append(.commit)
    }
}
