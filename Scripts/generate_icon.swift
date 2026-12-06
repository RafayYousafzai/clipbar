import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count > 1 else { exit(1) }
let iconsetPath = args[1]

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let s = CGFloat(px)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { continue }

    let inset = s * 0.09
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let colors = [
        CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: s * 0.5, y: s),
            end: CGPoint(x: s * 0.5, y: 0),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle glass border
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.17))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()
    ctx.restoreGState()

    // Clipboard body
    let boardW = s * 0.44
    let boardH = s * 0.50
    let boardX = (s - boardW) / 2.0
    let boardY = s * 0.22
    let boardR = boardW * 0.18
    let boardRect = CGRect(x: boardX, y: boardY, width: boardW, height: boardH)
    let boardPath = CGPath(roundedRect: boardRect, cornerWidth: boardR, cornerHeight: boardR, transform: nil)

    ctx.saveGState()
    ctx.addPath(boardPath)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.10))
    ctx.fillPath()
    ctx.addPath(boardPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.92))
    ctx.setLineWidth(max(1.4, s * 0.036))
    ctx.strokePath()
    ctx.restoreGState()

    // Clipboard top clip pill (accent blue)
    let clipW = boardW * 0.48
    let clipH = max(2.2, s * 0.078)
    let clipRect = CGRect(x: (s - clipW) / 2.0, y: boardY + boardH - clipH * 0.52, width: clipW, height: clipH)
    let clipPath = CGPath(roundedRect: clipRect, cornerWidth: clipH / 2, cornerHeight: clipH / 2, transform: nil)
    ctx.addPath(clipPath)
    ctx.setFillColor(CGColor(red: 0.24, green: 0.64, blue: 1.0, alpha: 1.0))
    ctx.fillPath()

    // Two clean content lines inside clipboard
    let lineH = max(1.5, s * 0.034)
    let line1Rect = CGRect(x: boardX + boardW * 0.20, y: boardY + boardH * 0.54, width: boardW * 0.60, height: lineH)
    let line2Rect = CGRect(x: boardX + boardW * 0.20, y: boardY + boardH * 0.34, width: boardW * 0.42, height: lineH)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.85))
    ctx.addPath(CGPath(roundedRect: line1Rect, cornerWidth: lineH / 2, cornerHeight: lineH / 2, transform: nil))
    ctx.fillPath()
    ctx.setFillColor(CGColor(red: 0.24, green: 0.64, blue: 1.0, alpha: 0.90))
    ctx.addPath(CGPath(roundedRect: line2Rect, cornerWidth: lineH / 2, cornerHeight: lineH / 2, transform: nil))
    ctx.fillPath()

    guard let cgImage = ctx.makeImage() else { continue }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    if let pngData = rep.representation(using: .png, properties: [:]) {
        let outURL = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
        try? pngData.write(to: outURL)
    }
}
