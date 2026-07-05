import Foundation

enum BubbleWindowSurface: Equatable {
    case windowGlass
    case swiftUISurface
}

enum BubbleSurfacePolicy {
    static func windowSurface(
        supportsWindowGlass: Bool,
        reduceTransparency: Bool
    ) -> BubbleWindowSurface {
        supportsWindowGlass && !reduceTransparency
            ? .windowGlass
            : .swiftUISurface
    }
}
