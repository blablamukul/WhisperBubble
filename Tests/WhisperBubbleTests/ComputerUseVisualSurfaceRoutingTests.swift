import XCTest
@testable import WhisperBubble

final class ComputerUseVisualSurfaceRoutingTests: XCTestCase {
    func testChromeAdapterKeepsNativeStatusPanelButSuppressesNativeActionOverlay() {
        let chrome = AppContext(
            name: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            processIdentifier: nil
        )

        XCTAssertTrue(ComputerUseVisualSurfaceRouting.shouldShowNativeStatusPanel(
            adapter: .chromeExtension,
            appContext: chrome
        ))
        XCTAssertFalse(ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
            adapter: .chromeExtension,
            appContext: chrome
        ))
    }

    func testChromeTargetSuppressesNativeActionOverlayBeforeAdapterIsReported() {
        let chrome = AppContext(
            name: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            processIdentifier: nil
        )

        XCTAssertTrue(ComputerUseVisualSurfaceRouting.shouldShowNativeStatusPanel(
            adapter: nil,
            appContext: chrome
        ))
        XCTAssertFalse(ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
            adapter: nil,
            appContext: chrome
        ))
    }

    func testNativeAppUsesNativeStatusPanelAndNativeActionOverlay() {
        let notes = AppContext(
            name: "Notes",
            bundleIdentifier: "com.apple.Notes",
            processIdentifier: nil
        )

        XCTAssertTrue(ComputerUseVisualSurfaceRouting.shouldShowNativeStatusPanel(
            adapter: nil,
            appContext: notes
        ))
        XCTAssertTrue(ComputerUseVisualSurfaceRouting.shouldUseNativeActionOverlay(
            adapter: nil,
            appContext: notes
        ))
    }
}
