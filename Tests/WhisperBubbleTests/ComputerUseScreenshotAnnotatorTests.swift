import CoreGraphics
import XCTest
@testable import WhisperBubble

final class ComputerUseScreenshotAnnotatorTests: XCTestCase {
    private let displayBounds = CGRect(x: 0, y: 0, width: 1470, height: 956)

    func testMarksScaleFramesIntoScreenshotPixelSpace() {
        let marks = ComputerUseScreenshotAnnotator.marks(
            for: [candidate(id: 7, frame: CGRect(x: 100, y: 200, width: 80, height: 30))],
            displayBounds: displayBounds,
            coordinateScale: 0.5,
            imageWidth: 735,
            imageHeight: 478
        )
        XCTAssertEqual(marks, [
            ComputerUseScreenshotMark(id: 7, rect: CGRect(x: 50, y: 100, width: 40, height: 15))
        ])
    }

    func testMarksDropOffDisplayZeroSizeAndFullScreenFrames() {
        let marks = ComputerUseScreenshotAnnotator.marks(
            for: [
                candidate(id: 1, frame: CGRect(x: -4000, y: 10, width: 50, height: 20)),
                candidate(id: 2, frame: CGRect(x: 10, y: 10, width: 0, height: 0)),
                candidate(id: 3, frame: displayBounds),
                candidate(id: 4, frame: nil),
                candidate(id: 5, frame: CGRect(x: 20, y: 20, width: 100, height: 40))
            ],
            displayBounds: displayBounds,
            coordinateScale: 1,
            imageWidth: 1470,
            imageHeight: 956
        )
        XCTAssertEqual(marks.map(\.id), [5])
    }

    func testMarksClampToImageBoundsAndHonorLimit() {
        let partiallyOffscreen = ComputerUseScreenshotAnnotator.marks(
            for: [candidate(id: 9, frame: CGRect(x: 1400, y: 900, width: 200, height: 200))],
            displayBounds: displayBounds,
            coordinateScale: 1,
            imageWidth: 1470,
            imageHeight: 956
        )
        XCTAssertEqual(partiallyOffscreen.count, 1)
        XCTAssertEqual(partiallyOffscreen[0].rect.maxX, 1470)
        XCTAssertEqual(partiallyOffscreen[0].rect.maxY, 956)

        let many = ComputerUseScreenshotAnnotator.marks(
            for: (1...100).map {
                candidate(id: $0, frame: CGRect(x: Double($0 * 10), y: 30, width: 8, height: 8))
            },
            displayBounds: CGRect(x: 0, y: 0, width: 4000, height: 956),
            coordinateScale: 1,
            imageWidth: 4000,
            imageHeight: 956,
            limit: 60
        )
        XCTAssertEqual(many.count, 60)
    }

    func testAnnotateDrawsOntoImage() throws {
        let image = try XCTUnwrap(solidImage(width: 200, height: 120))
        let annotated = ComputerUseScreenshotAnnotator.annotate(
            image,
            marks: [ComputerUseScreenshotMark(id: 12, rect: CGRect(x: 20, y: 20, width: 80, height: 30))]
        )
        let result = try XCTUnwrap(annotated)
        XCTAssertEqual(result.width, 200)
        XCTAssertEqual(result.height, 120)
        // The badge fill must change pixels inside the mark's top-left corner.
        XCTAssertNotEqual(
            pixel(of: result, x: 24, y: 24),
            pixel(of: image, x: 24, y: 24)
        )
    }

    private func candidate(id: Int, frame: CGRect?) -> ComputerUseScreenshotAnnotator.Candidate {
        ComputerUseScreenshotAnnotator.Candidate(id: id, eventFrame: frame)
    }

    private func solidImage(width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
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
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func pixel(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: &data,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return data
        }
        context.draw(
            image,
            in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height))
        )
        return data
    }
}
