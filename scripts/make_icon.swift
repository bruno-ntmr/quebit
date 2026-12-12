#!/usr/bin/env swift
// Renders the QueBit app icon (magnet + download arrow) into QueBit/Assets.xcassets/AppIcon.appiconset
// and the macOS menu bar template icon into QueBit/Assets.xcassets/MenuBarIcon.imageset.
// Coordinates follow design/icon-magnet.svg (1024×1024) and design/menubar-magnet.svg (18×18, y down).
//   swift scripts/make_icon.swift
import AppKit
import CoreGraphics
import SwiftUI

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ a: UInt32, _ b: UInt32) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [color(a), color(b)] as CFArray, locations: [0, 1])!
}

func render() -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // SVG-style coordinates: origin top-left, y down.
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)

    // Background squircle (Apple continuous superellipse, 824×824 on a 1024×1024 grid) with drop shadow
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: squircleRect).cgPath
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 44, color: color(0x000000, 0.45))
    ctx.addPath(squircle)
    ctx.setFillColor(color(0x1A1E26))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    ctx.drawLinearGradient(gradient(0x2A2F3A, 0x0E1117), start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
    // Subtle inner rim so dark edges stay crisp against a dark Dock
    ctx.addPath(squircle)
    ctx.setStrokeColor(color(0xFFFFFF, 0.14))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // Horseshoe body (red)
    let body = CGMutablePath()
    body.move(to: CGPoint(x: 318, y: 600))
    body.addLine(to: CGPoint(x: 318, y: 450))
    body.addArc(center: CGPoint(x: 512, y: 450), radius: 194, startAngle: .pi, endAngle: 0, clockwise: false)
    body.addLine(to: CGPoint(x: 706, y: 600))
    let bodyOutline = body.copy(strokingWithWidth: 150, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
    ctx.saveGState()
    ctx.addPath(bodyOutline)
    ctx.clip()
    ctx.drawLinearGradient(gradient(0xF87171, 0xB91C1C), start: CGPoint(x: 243, y: 181), end: CGPoint(x: 781, y: 675), options: [])
    ctx.restoreGState()

    // Steel poles
    for x in [243.0, 631.0] {
        let pole = CGRect(x: x, y: 600, width: 150, height: 112)
        ctx.saveGState()
        ctx.clip(to: pole)
        ctx.drawLinearGradient(gradient(0xF3F4F6, 0x9CA3AF), start: CGPoint(x: x, y: 0), end: CGPoint(x: x + 150, y: 0), options: [])
        ctx.restoreGState()
    }

    // Download arrow
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 512, y: 470))
    arrow.addLine(to: CGPoint(x: 512, y: 690))
    arrow.move(to: CGPoint(x: 444, y: 622))
    arrow.addLine(to: CGPoint(x: 512, y: 690))
    arrow.addLine(to: CGPoint(x: 580, y: 622))
    ctx.addPath(arrow)
    ctx.setStrokeColor(color(0xFDE68A))
    ctx.setLineWidth(48)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    return ctx.makeImage()!
}

func renderMenuBar(scale: Int) -> CGImage {
    let px = 18 * scale
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    // SVG-style 18×18 coordinate space: origin top-left, y down.
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))

    let ink = color(0x000000)

    // Horseshoe body
    let body = CGMutablePath()
    body.move(to: CGPoint(x: 4, y: 12))
    body.addLine(to: CGPoint(x: 4, y: 8))
    body.addArc(center: CGPoint(x: 9, y: 8), radius: 5, startAngle: .pi, endAngle: 0, clockwise: false)
    body.addLine(to: CGPoint(x: 14, y: 12))
    ctx.addPath(body)
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(3)
    ctx.setLineCap(.butt)
    ctx.strokePath()

    // Magnet pole tips (separated by 1.5 pt gap so the silhouette reads as a magnet in monochrome)
    ctx.setFillColor(ink)
    for x in [2.5, 12.5] {
        let pole = CGPath(roundedRect: CGRect(x: x, y: 13.5, width: 3, height: 3),
                          cornerWidth: 0.35, cornerHeight: 0.35, transform: nil)
        ctx.addPath(pole)
        ctx.fillPath()
    }

    // Download arrow
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 9, y: 8.75))
    arrow.addLine(to: CGPoint(x: 9, y: 15.25))
    arrow.move(to: CGPoint(x: 7, y: 13.15))
    arrow.addLine(to: CGPoint(x: 9, y: 15.35))
    arrow.addLine(to: CGPoint(x: 11, y: 13.15))
    ctx.addPath(arrow)
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(1.75)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    return ctx.makeImage()!
}

func write(_ image: CGImage, pixels: Int, to url: URL) {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

func writeExact(_ image: CGImage, to url: URL) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let iconset = root.appending(path: "QueBit/Assets.xcassets/AppIcon.appiconset")
let image = render()

var entries: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        write(image, pixels: points * scale, to: iconset.appending(path: name))
        entries.append(["idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)", "filename": name])
    }
}
let contents: [String: Any] = ["images": entries, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: iconset.appending(path: "Contents.json"))
write(image, pixels: 1024, to: root.appending(path: "design/icon-1024.png"))
print("icon written to \(iconset.path)")

let menuBarSet = root.appending(path: "QueBit/Assets.xcassets/MenuBarIcon.imageset")
try! FileManager.default.createDirectory(at: menuBarSet, withIntermediateDirectories: true)
var menuBarEntries: [[String: String]] = []
for scale in [1, 2] {
    let name = "menubar_18x18\(scale == 2 ? "@2x" : "").png"
    writeExact(renderMenuBar(scale: scale), to: menuBarSet.appending(path: name))
    menuBarEntries.append(["idiom": "mac", "scale": "\(scale)x", "filename": name])
}
let menuBarContents: [String: Any] = [
    "images": menuBarEntries,
    "info": ["author": "xcode", "version": 1],
    "properties": ["template-rendering-intent": "template"],
]
let menuBarJson = try! JSONSerialization.data(withJSONObject: menuBarContents, options: [.prettyPrinted, .sortedKeys])
try! menuBarJson.write(to: menuBarSet.appending(path: "Contents.json"))
print("menu bar icon written to \(menuBarSet.path)")
