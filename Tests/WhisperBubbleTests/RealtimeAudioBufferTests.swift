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

    func testCloseDropsBufferedAudioAndPreventsAttach() {
        let buffer = RealtimeAudioBuffer()
        buffer.append(Data([0x0B]))
        buffer.close()

        let client = RecordingRealtimeAudioClient()
        let result = buffer.attach(client)

        XCTAssertFalse(result.didAttach)
        XCTAssertFalse(result.didSendCommit)
        XCTAssertFalse(buffer.requestCommit())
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
