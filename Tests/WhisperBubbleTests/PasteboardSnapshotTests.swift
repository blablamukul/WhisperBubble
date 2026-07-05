import AppKit
import XCTest
@testable import WhisperBubble

final class PasteboardSnapshotTests: XCTestCase {
    func testRestoreWithoutCapturedItemsClearsTemporaryContents() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("WhisperBubbleTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("temporary dictated text", forType: .string)
        pasteboard.writeObjects([item])

        PasteboardSnapshot(items: nil).restore(to: pasteboard)

        XCTAssertNil(pasteboard.string(forType: .string))
    }

    func testRestoreWithCapturedItemsRestoresPreviousContents() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("WhisperBubbleTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        let temporary = NSPasteboardItem()
        temporary.setString("temporary dictated text", forType: .string)
        pasteboard.writeObjects([temporary])

        PasteboardSnapshot(items: [
            [.string: Data("original clipboard".utf8)]
        ]).restore(to: pasteboard)

        XCTAssertEqual(pasteboard.string(forType: .string), "original clipboard")
    }
}
