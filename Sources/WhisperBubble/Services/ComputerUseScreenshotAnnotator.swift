import CoreGraphics
import CoreText
import Foundation

/// One numbered badge on the observation screenshot. `rect` is the control's
/// frame in screenshot pixel space (top-left origin, matching CG display
/// coordinates scaled by the screenshot's coordinate scale).
struct ComputerUseScreenshotMark: Equatable {
    let id: Int
    let rect: CGRect
}

/// Set-of-marks annotation: draws numbered badges at interactive controls so
/// providers can ground clicks against the same element ids the context text
/// and accessibility tree use. Turns coordinate grounding (hard for a general
/// model) into number reading (easy), while coordinates remain valid because
/// badges are drawn inside the control's own frame.
enum ComputerUseScreenshotAnnotator {
    struct Candidate {
        let id: Int
        /// Control frame in CG display coordinates (points, top-left origin).
        let eventFrame: CGRect?
    }

    /// Maps control frames into screenshot pixel space and filters out marks
    /// that cannot be drawn usefully: off-display frames, zero-size frames,
    /// and near-full-screen containers that would only add noise.
    static func marks(
        for candidates: [Candidate],
        displayBounds: CGRect,
        coordinateScale: Double,
        imageWidth: Int,
        imageHeight: Int,
        limit: Int = 60
    ) -> [ComputerUseScreenshotMark] {
        guard coordinateScale > 0, imageWidth > 0, imageHeight > 0 else { return [] }
        let imageBounds = CGRect(x: 0, y: 0, width: CGFloat(imageWidth), height: CGFloat(imageHeight))
        let maxMarkArea = imageBounds.width * imageBounds.height * 0.5

        var marks: [ComputerUseScreenshotMark] = []
        for candidate in candidates {
            guard marks.count < limit else { break }
            guard let frame = candidate.eventFrame,
                  frame.width > 1,
                  frame.height > 1,
                  displayBounds.intersects(frame)
            else {
                continue
            }

            let scaled = CGRect(
                x: (frame.minX - displayBounds.minX) * coordinateScale,
                y: (frame.minY - displayBounds.minY) * coordinateScale,
                width: frame.width * coordinateScale,
                height: frame.height * coordinateScale
            ).intersection(imageBounds)

            guard !scaled.isNull,
                  scaled.width >= 4,
                  scaled.height >= 4,
                  scaled.width * scaled.height <= maxMarkArea
            else {
                continue
            }
            marks.append(ComputerUseScreenshotMark(id: candidate.id, rect: scaled.integral))
        }
        return marks
    }

    /// Draws outline + numbered badge for each mark. The badge sits inside the
    /// control's top-left corner so a click aimed at the badge still lands on
    /// the control.
    static func annotate(_ image: CGImage, marks: [ComputerUseScreenshotMark]) -> CGImage? {
        guard !marks.isEmpty else { return image }
        let width = image.width
        let height = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let outlineColor = CGColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 0.9)
        let badgeColor = CGColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 0.95)
        let textColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

        for mark in marks {
            // Marks are in top-left-origin screenshot space; CG contexts draw
            // bottom-left-origin.
            let flipped = CGRect(
                x: mark.rect.minX,
                y: CGFloat(height) - mark.rect.maxY,
                width: mark.rect.width,
                height: mark.rect.height
            )

            context.setStrokeColor(outlineColor)
            context.setLineWidth(1.5)
            context.stroke(flipped.insetBy(dx: 0.75, dy: 0.75))

            let label = "\(mark.id)" as CFString
            let fontSize: CGFloat = 11
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: textColor
            ]
            let attributed = CFAttributedStringCreate(nil, label, attributes as CFDictionary)!
            let line = CTLineCreateWithAttributedString(attributed)
            let textBounds = CTLineGetImageBounds(line, context)

            let padding: CGFloat = 3
            let badgeWidth = max(textBounds.width + padding * 2, 13)
            let badgeHeight = fontSize + padding * 2 - 1
            // Inside the control's top-left corner.
            let badgeRect = CGRect(
                x: flipped.minX,
                y: flipped.maxY - badgeHeight,
                width: badgeWidth,
                height: badgeHeight
            )

            context.setFillColor(badgeColor)
            let badgePath = CGPath(
                roundedRect: badgeRect,
                cornerWidth: 3,
                cornerHeight: 3,
                transform: nil
            )
            context.addPath(badgePath)
            context.fillPath()

            context.textPosition = CGPoint(
                x: badgeRect.minX + (badgeRect.width - textBounds.width) / 2,
                y: badgeRect.minY + (badgeRect.height - textBounds.height) / 2 + 0.5
            )
            CTLineDraw(line, context)
        }

        return context.makeImage()
    }
}
