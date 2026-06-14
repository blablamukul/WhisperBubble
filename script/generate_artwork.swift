#!/usr/bin/env swift
import AppKit
import Foundation

let fileManager = FileManager.default
let rootURL = URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
let assetsURL = rootURL.appendingPathComponent("assets", isDirectory: true)
let iconsetURL = assetsURL.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let installerBackdropURL = assetsURL.appendingPathComponent("InstallerBackdrop.png")
let installerBackdropTextureURL = assetsURL.appendingPathComponent("InstallerBackdropTexture.png")
let installerFullBackgroundURL = assetsURL.appendingPathComponent("InstallerFullBackground.png")

try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
try? fileManager.removeItem(at: iconsetURL)
try fileManager.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
}

func image(size: CGSize, draw: (CGRect) -> Void) -> NSImage {
    let image = NSImage(size: size)
    image.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(CGRect(origin: .zero, size: size))
    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, to url: URL) throws {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.representation(using: .png, properties: [:])
    else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url)
}

func drawCenteredText(_ text: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    text.draw(
        in: rect,
        withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: style
        ]
    )
}

func drawText(_ text: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    text.draw(
        in: rect,
        withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color
        ]
    )
}

func appIcon(size: CGFloat) -> NSImage {
    image(size: CGSize(width: size, height: size)) { rect in
        NSColor.clear.setFill()
        rect.fill()

        let tile = rect.insetBy(dx: size * 0.06, dy: size * 0.06)
        let tilePath = NSBezierPath(roundedRect: tile, xRadius: size * 0.22, yRadius: size * 0.22)
        NSGradient(colors: [
            color(245, 249, 250),
            color(206, 222, 230),
            color(90, 117, 132)
        ])!.draw(in: tilePath, angle: -35)

        color(255, 255, 255, 0.45).setStroke()
        tilePath.lineWidth = max(1, size * 0.014)
        tilePath.stroke()

        let bubble = CGRect(
            x: size * 0.19,
            y: size * 0.31,
            width: size * 0.62,
            height: size * 0.38
        )
        let bubblePath = NSBezierPath(roundedRect: bubble, xRadius: bubble.height / 2, yRadius: bubble.height / 2)
        color(255, 255, 255, 0.32).setFill()
        bubblePath.fill()
        color(255, 255, 255, 0.78).setStroke()
        bubblePath.lineWidth = max(1, size * 0.012)
        bubblePath.stroke()

        let barWidth = max(2, size * 0.026)
        let gap = size * 0.032
        let bars: [CGFloat] = [0.24, 0.46, 0.7, 0.44, 0.28]
        let totalWidth = CGFloat(bars.count) * barWidth + CGFloat(bars.count - 1) * gap
        let startX = rect.midX - totalWidth / 2
        for (index, scale) in bars.enumerated() {
            let height = bubble.height * scale
            let barRect = CGRect(
                x: startX + CGFloat(index) * (barWidth + gap),
                y: bubble.midY - height / 2,
                width: barWidth,
                height: height
            )
            let path = NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2)
            color(32, 47, 55, 0.72).setFill()
            path.fill()
            color(255, 255, 255, 0.42).setStroke()
            path.lineWidth = max(0.5, size * 0.003)
            path.stroke()
        }

        let glint = NSBezierPath()
        glint.move(to: CGPoint(x: size * 0.24, y: size * 0.72))
        glint.curve(
            to: CGPoint(x: size * 0.7, y: size * 0.78),
            controlPoint1: CGPoint(x: size * 0.36, y: size * 0.82),
            controlPoint2: CGPoint(x: size * 0.56, y: size * 0.84)
        )
        color(255, 255, 255, 0.48).setStroke()
        glint.lineWidth = max(1, size * 0.018)
        glint.lineCapStyle = .round
        glint.stroke()
    }
}

let iconSizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, size) in iconSizes {
    try savePNG(appIcon(size: size), to: iconsetURL.appendingPathComponent(name))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = [
    "-c",
    "icns",
    iconsetURL.path,
    "-o",
    assetsURL.appendingPathComponent("AppIcon.icns").path
]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    throw CocoaError(.fileWriteUnknown)
}

let dmgBackground = image(size: CGSize(width: 768, height: 512)) { rect in
    if let backdrop = NSImage(contentsOf: installerBackdropURL) {
        backdrop.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        color(255, 255, 255, 0.06).setFill()
        rect.fill()
    } else if let backdrop = NSImage(contentsOf: installerFullBackgroundURL) {
        backdrop.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        color(255, 255, 255, 0.04).setFill()
        rect.fill()
    } else if let backdrop = NSImage(contentsOf: installerBackdropTextureURL) {
        backdrop.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        color(255, 255, 255, 0.08).setFill()
        rect.fill()
    } else {
        NSGradient(colors: [
            color(247, 249, 249),
            color(226, 234, 237),
            color(210, 222, 227)
        ])!.draw(in: rect, angle: -28)

        let plate = CGRect(x: 42, y: 70, width: 576, height: 250)
        let platePath = NSBezierPath(roundedRect: plate, xRadius: 36, yRadius: 36)
        color(255, 255, 255, 0.34).setFill()
        platePath.fill()
        color(255, 255, 255, 0.78).setStroke()
        platePath.lineWidth = 1.4
        platePath.stroke()
    }

    drawText(
        "WhisperBubble",
        in: CGRect(x: 48, y: 426, width: 390, height: 38),
        size: 29,
        weight: .semibold,
        color: color(23, 34, 39, 0.88)
    )
    drawText(
        "drag once, then dictate anywhere",
        in: CGRect(x: 50, y: 398, width: 390, height: 24),
        size: 15,
        weight: .medium,
        color: color(47, 65, 73, 0.58)
    )
}

try savePNG(dmgBackground, to: assetsURL.appendingPathComponent("WhisperBubble-DMG.png"))
print("Generated artwork in \(assetsURL.path)")
