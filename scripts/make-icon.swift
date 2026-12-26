// Draws the app icon: the battery ring of the menu bar around a P. The P is one line that
// starts as a rounded square, the device, and ends in an arrow, the level it sends out.
// It is drawn by hand, because Apple's fonts and symbols may not be used in logos.
//
// Run:    swift scripts/make-icon.swift
import AppKit
import SwiftUI

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let icons = root.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [red / 255, green / 255, blue / 255, alpha])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

func line(_ path: CGPath, _ width: CGFloat) -> CGPath {
    path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
}

func fill(_ context: CGContext, _ path: CGPath, _ gradient: CGGradient, from start: CGPoint, to end: CGPoint) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

/// Shadows ignore the scale of the drawing, so it is passed in. Everything drawn gets one shadow.
func withShadow(_ context: CGContext, _ scale: CGFloat, y: CGFloat, blur: CGFloat, _ color: CGColor, draw: () -> Void) {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: y * scale), blur: blur * scale, color: color)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    draw()
    context.endTransparencyLayer()
    context.restoreGState()
}

/// Draws on Apple's grid: a rounded square of 824 in a canvas of 1024.
func icon(pixels: Int) -> CGImage {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    // The smallest sizes show only the P, larger. Anything else would blur.
    let isSmall = pixels <= 32

    let square = RoundedRectangle(cornerRadius: 185, style: .continuous)
        .path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath
    let green = gradient([(0, color(82, 222, 128)), (0.5, color(26, 166, 88)), (1, color(4, 98, 62))])
    let paintSquare = { fill(context, square, green, from: CGPoint(x: 380, y: 924), to: CGPoint(x: 640, y: 100)) }
    if isSmall { paintSquare() } else {
        withShadow(context, scale, y: -12, blur: 24, color(0, 0, 0, 0.35), draw: paintSquare)
    }

    // Light from the upper left.
    context.saveGState()
    context.addPath(square)
    context.clip()
    let light = CGPoint(x: 330, y: 880)
    context.drawRadialGradient(gradient([(0, color(220, 255, 200, 0.38)), (1, color(220, 255, 200, 0))]),
                               startCenter: light, startRadius: 0, endCenter: light, endRadius: 620, options: [])
    if !isSmall {
        let rim = gradient([(0, color(255, 255, 255, 0.65)), (0.45, color(255, 255, 255, 0.05)), (1, color(255, 255, 255, 0.18))])
        fill(context, line(square, 14), rim, from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100))
    }
    context.restoreGState()

    if !isSmall { drawRing(context, scale) }

    context.translateBy(x: 512, y: 512)
    if isSmall {
        context.scaleBy(x: 1.5, y: 1.5)
        drawLetter(context)
    } else {
        withShadow(context, scale, y: -10, blur: 26, color(0, 50, 30, 0.5)) { drawLetter(context) }
    }
    return context.makeImage()!
}

func drawRing(_ context: CGContext, _ scale: CGFloat) {
    let center = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 292, width: CGFloat = 50
    let groove = CGPath(ellipseIn: CGRect(x: 512 - radius, y: 512 - radius, width: radius * 2, height: radius * 2), transform: nil)
        .copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
    fill(context, groove, gradient([(0, color(0, 50, 30, 0.42)), (1, color(0, 50, 30, 0.16))]),
         from: CGPoint(x: 512, y: 830), to: CGPoint(x: 512, y: 190))

    // The level: 80%, brighter towards its end.
    let start = CGFloat.pi / 2, length = -2 * CGFloat.pi * 0.8
    let level = CGMutablePath()
    level.addArc(center: center, radius: radius, startAngle: start, endAngle: start + length, clockwise: true)
    withShadow(context, scale, y: -6, blur: 18, color(0, 60, 35, 0.45)) {
        context.addPath(line(level, width))
        context.clip()
        let steps = 240
        for step in -20..<(steps + 20) {
            let part = min(1, max(0, CGFloat(step) / CGFloat(steps)))
            let white = part * part * (3 - 2 * part)
            context.setFillColor(color(176 + 79 * white, 246 + 9 * white, 200 + 55 * white))
            let angle = start + length * CGFloat(step) / CGFloat(steps)
            context.move(to: center)
            // Each step reaches into the next one, so no gaps show.
            context.addArc(center: center, radius: 400, startAngle: angle, endAngle: angle + length * 2.2 / CGFloat(steps), clockwise: true)
            context.closePath()
            context.fillPath()
        }
    }
}

/// The P, around the middle of the icon.
func drawLetter(_ context: CGContext) {
    let stem: CGFloat = -66, right: CGFloat = 122, top: CGFloat = 160, bottom: CGFloat = -26
    let tip: CGFloat = -186, head: CGFloat = 62, corner: CGFloat = 64, width: CGFloat = 52
    let letter = CGMutablePath()
    letter.move(to: CGPoint(x: stem, y: tip))
    letter.addLine(to: CGPoint(x: stem, y: top - corner))
    letter.addArc(tangent1End: CGPoint(x: stem, y: top), tangent2End: CGPoint(x: 0, y: top), radius: corner)
    letter.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: 0), radius: corner)
    letter.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: 0, y: bottom), radius: corner)
    letter.addLine(to: CGPoint(x: stem + 78, y: bottom))
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: stem - head, y: tip + head))
    arrow.addLine(to: CGPoint(x: stem, y: tip))
    arrow.addLine(to: CGPoint(x: stem + head, y: tip + head))

    let white = gradient([(0, color(255, 255, 255)), (1, color(198, 242, 214))])
    for path in [letter, arrow] {
        fill(context, line(path, width), white, from: CGPoint(x: -40, y: 190), to: CGPoint(x: 60, y: -200))
    }
}

func png(pixels: Int) -> Data {
    NSBitmapImageRep(cgImage: icon(pixels: pixels)).representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon-\(points * scale).png"
        try png(pixels: points * scale).write(to: icons.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let info: [String: Any] = ["version": 1, "author": "xcode"]
let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys]
try JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: options)
    .write(to: icons.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": info], options: options)
    .write(to: icons.deletingLastPathComponent().appendingPathComponent("Contents.json"))
try png(pixels: 256).write(to: root.appendingPathComponent("docs/images/icon.png"))
print("Icon written to \(icons.path)")
