import XCTest
@testable import WhisperBubble

final class BubbleSurfacePolicyTests: XCTestCase {
    func testMacOS26UsesWindowGlassWhenTransparencyIsAllowed() {
        XCTAssertEqual(
            BubbleSurfacePolicy.windowSurface(
                supportsWindowGlass: true,
                reduceTransparency: false
            ),
            .windowGlass
        )
    }

    func testReduceTransparencyDisablesWindowGlass() {
        XCTAssertEqual(
            BubbleSurfacePolicy.windowSurface(
                supportsWindowGlass: true,
                reduceTransparency: true
            ),
            .swiftUISurface
        )
    }

    func testPreMacOS26UsesSwiftUISurfaceFallback() {
        XCTAssertEqual(
            BubbleSurfacePolicy.windowSurface(
                supportsWindowGlass: false,
                reduceTransparency: false
            ),
            .swiftUISurface
        )
    }
}
