#!/usr/bin/env swift
// アプリアイコンを描画する。
//   swift scripts/make-icon.swift png <variant> <out.png> [size]
//   swift scripts/make-icon.swift sheet <out.png>            （全案を並べたプレビュー）
//   swift scripts/make-icon.swift icns <variant> <out.icns>
// 1024px キャンバスに 824px の角丸（Apple の macOS アイコングリッド）を置く。
import AppKit

enum Variant: String, CaseIterable {
    case midnight, daylight, clock, keyhole
}

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha)
}

let canvas: CGFloat = 1024
let center = CGPoint(x: 512, y: 512)
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

func drawTile(_ ctx: CGContext, top: UInt32, bottom: UInt32, border: CGColor? = nil) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.3))
    ctx.addPath(tilePath)
    ctx.setFillColor(rgb(bottom))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    ctx.restoreGState()

    if let border {
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.setStrokeColor(border)
        ctx.setLineWidth(4)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

// 鍵の輪郭。原点が持ち手（bow）の中心、軸は +x 方向、歯は -y 側。
// 持ち手の輪は even-odd、軸と歯は重なりを許す nonzero で塗るため別パスにする。
func keyPaths(bow: CGFloat, hole: CGFloat, length: CGFloat, thickness: CGFloat) -> (ring: CGPath, body: CGPath) {
    let ring = CGMutablePath()
    ring.addEllipse(in: CGRect(x: -bow, y: -bow, width: bow * 2, height: bow * 2))
    ring.addEllipse(in: CGRect(x: -hole, y: -hole, width: hole * 2, height: hole * 2))
    let body = CGMutablePath()
    let half = thickness / 2
    let start = (bow + hole) / 2
    body.addRoundedRect(in: CGRect(x: start, y: -half, width: length - start, height: thickness), cornerWidth: half * 0.5, cornerHeight: half * 0.5)
    let toothW = thickness * 0.85
    body.addRect(CGRect(x: length - toothW, y: -half - thickness * 1.2, width: toothW, height: thickness * 1.2 + half))
    body.addRect(CGRect(x: length - toothW * 2.5, y: -half - thickness * 0.8, width: toothW, height: thickness * 0.8 + half))
    return (ring, body)
}

func drawKey(_ ctx: CGContext, color: CGColor, bow: CGFloat = 125, hole: CGFloat = 52, length: CGFloat = 440, thickness: CGFloat = 62, angle: CGFloat = -.pi / 4) {
    let span = bow + length
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angle)
    ctx.translateBy(x: -span / 2 + bow, y: thickness * 0.4)
    let paths = keyPaths(bow: bow, hole: hole, length: length, thickness: thickness)
    ctx.setFillColor(color)
    ctx.addPath(paths.ring)
    ctx.fillPath(using: .evenOdd)
    ctx.addPath(paths.body)
    ctx.fillPath(using: .winding)
    ctx.restoreGState()
}

func drawRing(_ ctx: CGContext, radius: CGFloat, width: CGFloat, track: CGColor, arc: CGColor, fraction: CGFloat) {
    ctx.saveGState()
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(track)
    ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    ctx.strokePath()
    ctx.setStrokeColor(arc)
    ctx.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * fraction, clockwise: true)
    ctx.strokePath()
    ctx.restoreGState()
}

func draw(_ variant: Variant, in ctx: CGContext) {
    switch variant {
    case .midnight:
        drawTile(ctx, top: 0x1B2A6B, bottom: 0x0E8C9A)
        drawRing(ctx, radius: 318, width: 34, track: rgb(0xFFFFFF, 0.16), arc: rgb(0x7CF3E6), fraction: 0.78)
        drawKey(ctx, color: rgb(0xFFFFFF))

    case .daylight:
        drawTile(ctx, top: 0xFFFFFF, bottom: 0xE3E9F3, border: rgb(0x000000, 0.06))
        drawRing(ctx, radius: 318, width: 34, track: rgb(0x1F2A44, 0.08), arc: rgb(0xFF7A30), fraction: 0.78)
        drawKey(ctx, color: rgb(0x1F2A44))

    case .clock:
        drawTile(ctx, top: 0x0F5132, bottom: 0x2DBE7E)
        let bow: CGFloat = 170, hole: CGFloat = 112, length: CGFloat = 420, thickness: CGFloat = 66
        let angle: CGFloat = -.pi / 4
        drawKey(ctx, color: rgb(0xFFFFFF), bow: bow, hole: hole, length: length, thickness: thickness, angle: angle)
        // 持ち手の穴の中に残り時間のパイ
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        ctx.translateBy(x: -(bow + length) / 2 + bow, y: thickness * 0.4)
        ctx.rotate(by: -angle)
        let r = hole - 22
        ctx.move(to: .zero)
        ctx.addArc(center: .zero, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * 0.7, clockwise: true)
        ctx.closePath()
        ctx.setFillColor(rgb(0xFFFFFF))
        ctx.fillPath()
        ctx.restoreGState()

    case .keyhole:
        drawTile(ctx, top: 0xFFA41B, bottom: 0xFF4F3A)
        let ticks = 30, lit = 21
        for i in 0..<ticks {
            let a = .pi / 2 - CGFloat(i) / CGFloat(ticks) * 2 * .pi
            let inner: CGFloat = 282, outer: CGFloat = 338
            ctx.move(to: CGPoint(x: center.x + cos(a) * inner, y: center.y + sin(a) * inner))
            ctx.addLine(to: CGPoint(x: center.x + cos(a) * outer, y: center.y + sin(a) * outer))
            ctx.setStrokeColor(rgb(0xFFFFFF, i < lit ? 1 : 0.3))
            ctx.setLineWidth(20)
            ctx.setLineCap(.round)
            ctx.strokePath()
        }
        ctx.setFillColor(rgb(0xFFFFFF))
        ctx.addEllipse(in: CGRect(x: center.x - 92, y: center.y + 2, width: 184, height: 184))
        ctx.fillPath()
        ctx.move(to: CGPoint(x: center.x - 52, y: center.y + 60))
        ctx.addLine(to: CGPoint(x: center.x + 52, y: center.y + 60))
        ctx.addLine(to: CGPoint(x: center.x + 78, y: center.y - 170))
        ctx.addQuadCurve(to: CGPoint(x: center.x - 78, y: center.y - 170), control: CGPoint(x: center.x, y: center.y - 186))
        ctx.closePath()
        ctx.fillPath()
    }
}

func render(_ variant: Variant, size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    draw(variant, in: ctx)
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to path: String) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

func sheet(to path: String) throws {
    let cell = 512, pad = 40, label = 56
    let variants = Variant.allCases
    let width = pad + variants.count * (cell + pad)
    let height = pad * 2 + cell + label
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.93, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    for (i, v) in variants.enumerated() {
        let x = pad + i * (cell + pad)
        let icon = NSImage(size: NSSize(width: cell, height: cell))
        icon.addRepresentation(render(v, size: cell))
        icon.draw(in: NSRect(x: x, y: pad + label, width: cell, height: cell))
        let title = "\(Character(UnicodeScalar(65 + i)!)): \(v.rawValue)" as NSString
        title.draw(at: NSPoint(x: x + 16, y: pad), withAttributes: [.font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    try writePNG(rep, to: path)
}

func icns(_ variant: Variant, to path: String) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for base in [16, 32, 128, 256, 512] {
        try writePNG(render(variant, size: base), to: dir.appendingPathComponent("icon_\(base)x\(base).png").path)
        try writePNG(render(variant, size: base * 2), to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png").path)
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    p.arguments = ["-c", "icns", dir.path, "-o", path]
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw NSError(domain: "iconutil", code: Int(p.terminationStatus)) }
}

let args = CommandLine.arguments.dropFirst()
func usage() -> Never {
    print("usage: make-icon.swift png <variant> <out.png> [size] | sheet <out.png> | icns <variant> <out.icns>")
    print("variants: \(Variant.allCases.map(\.rawValue).joined(separator: ", "))")
    exit(1)
}
switch args.first {
case "png":
    guard args.count >= 3, let v = Variant(rawValue: args[args.startIndex + 1]) else { usage() }
    let size = args.count >= 4 ? Int(args[args.startIndex + 3]) ?? 1024 : 1024
    try writePNG(render(v, size: size), to: args[args.startIndex + 2])
case "sheet":
    guard args.count >= 2 else { usage() }
    try sheet(to: args[args.startIndex + 1])
case "icns":
    guard args.count >= 3, let v = Variant(rawValue: args[args.startIndex + 1]) else { usage() }
    try icns(v, to: args[args.startIndex + 2])
default:
    usage()
}
