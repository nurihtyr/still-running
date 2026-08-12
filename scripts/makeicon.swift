import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Renders the app icon. The mark is the one the menu bar already uses for the
// state you open the app in: circle.dotted.circle — something is left over.
// Amber is the app's "this is burning a core" colour, and it is the only
// colour here, so the icon says the same thing the menu bar does.

let args = CommandLine.arguments
let variant = args.count > 1 ? Int(args[1])! : 1
let size = args.count > 2 ? Int(args[2])! : 1024
let outPath = args.count > 3 ? args[3] : "icon.png"

let S = CGFloat(size)
let scale = S / 1024.0   // every measurement below is in 1024-space

let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size,
                          bitsPerComponent: 8, bytesPerRow: 0,
                          space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("no context")
}
ctx.interpolationQuality = .high
ctx.setAllowsAntialiasing(true)

func px(_ v: CGFloat) -> CGFloat { v * scale }

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

// macOS puts the artwork on a squircle inset from the full canvas.
let inset: CGFloat = 100
let side = 1024 - inset * 2
let corner: CGFloat = 185
let plate = CGRect(x: px(inset), y: px(inset), width: px(side), height: px(side))

let squircle = CGPath(roundedRect: plate,
                      cornerWidth: px(corner), cornerHeight: px(corner),
                      transform: nil)

// --- ground -----------------------------------------------------------------
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

// Not pure black: a flat black plate looks like a hole in a light Dock.
let groundTop = rgb(0.13, 0.16, 0.20)
let groundBottom = rgb(0.05, 0.07, 0.10)
if let grad = CGGradient(colorsSpace: cs,
                         colors: [groundTop, groundBottom] as CFArray,
                         locations: [0, 1]) {
    ctx.drawLinearGradient(grad,
                           start: CGPoint(x: 0, y: S),
                           end: CGPoint(x: 0, y: 0),
                           options: [])
}

// A warm lift from below, so the plate feels lit by the thing it is watching.
if let glow = CGGradient(colorsSpace: cs,
                         colors: [rgb(0.98, 0.62, 0.16, 0.22),
                                  rgb(0.98, 0.62, 0.16, 0.0)] as CFArray,
                         locations: [0, 1]) {
    ctx.drawRadialGradient(glow,
                           startCenter: CGPoint(x: S / 2, y: px(300)), startRadius: 0,
                           endCenter: CGPoint(x: S / 2, y: px(300)), endRadius: px(520),
                           options: [])
}
ctx.restoreGState()

let centre = CGPoint(x: S / 2, y: S / 2)
let amber = rgb(0.98, 0.63, 0.15)
let amberDim = rgb(0.85, 0.53, 0.13)
let bone = rgb(0.93, 0.95, 0.97)
let slate = rgb(0.52, 0.59, 0.67)

func dottedRing(radius: CGFloat, lineWidth: CGFloat, dashes: Int, color: CGColor, gapRatio: CGFloat = 1.0) {
    let circumference = 2 * .pi * radius
    let unit = circumference / CGFloat(dashes)
    let dash = unit / (1 + gapRatio)
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [dash, unit - dash])
    ctx.addArc(center: centre, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
}

switch variant {
case 1:
    // Dotted outer ring, solid inner disc. Closest to circle.dotted.circle.
    dottedRing(radius: px(300), lineWidth: px(58), dashes: 16, color: amber, gapRatio: 0.85)
    ctx.setFillColor(bone)
    ctx.addArc(center: centre, radius: px(150), startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.fillPath()

case 2:
    // The ring alone, bigger and emptier — the machine with nothing in it.
    dottedRing(radius: px(290), lineWidth: px(72), dashes: 14, color: amber, gapRatio: 0.9)

case 3:
    // A quiet ring with one arc still lit: most of it is fine, one thing is not.
    ctx.setStrokeColor(slate)
    ctx.setLineWidth(px(60))
    ctx.setLineCap(.butt)
    ctx.addArc(center: centre, radius: px(295),
               startAngle: .pi * 0.35, endAngle: .pi * 2 + .pi * 0.05, clockwise: false)
    ctx.strokePath()

    ctx.setStrokeColor(amber)
    ctx.setLineWidth(px(60))
    ctx.setLineCap(.round)
    ctx.addArc(center: centre, radius: px(295),
               startAngle: .pi * 0.10, endAngle: .pi * 0.30, clockwise: false)
    ctx.strokePath()

    ctx.setFillColor(amberDim)
    ctx.addArc(center: centre, radius: px(96), startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.fillPath()

case 4:
    // Genuinely dotted: enough dashes that the gaps survive, and a small disc
    // so the ring is the thing you see rather than the hole in it.
    dottedRing(radius: px(298), lineWidth: px(46), dashes: 22, color: amber, gapRatio: 1.1)
    ctx.setFillColor(bone)
    ctx.addArc(center: centre, radius: px(112), startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.fillPath()

case 5:
    // Variant 3's idea, built properly: one continuous ring drawn in two
    // colours from the same geometry, so there is no seam to go wrong, and a
    // bone centre rather than a muddy one.
    let r = px(292)
    let w = px(62)
    let lit = CGFloat.pi * 0.42   // how much of the ring is still going

    ctx.setLineCap(.round)

    ctx.setStrokeColor(slate)
    ctx.setLineWidth(w)
    ctx.addArc(center: centre, radius: r,
               startAngle: lit + .pi * 0.06,
               endAngle: .pi * 2 - .pi * 0.06,
               clockwise: false)
    ctx.strokePath()

    ctx.setStrokeColor(amber)
    ctx.setLineWidth(w)
    ctx.addArc(center: centre, radius: r, startAngle: 0, endAngle: lit, clockwise: false)
    ctx.strokePath()

    ctx.setFillColor(bone)
    ctx.addArc(center: centre, radius: px(108), startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.fillPath()

default:
    fatalError("unknown variant")
}

// A hairline edge keeps the plate from dissolving into a dark wallpaper.
ctx.saveGState()
ctx.addPath(squircle)
ctx.setStrokeColor(rgb(1, 1, 1, 0.10))
ctx.setLineWidth(max(1, px(3)))
ctx.strokePath()
ctx.restoreGState()

guard let image = ctx.makeImage() else { fatalError("no image") }
let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("no destination")
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("write failed") }
print("wrote \(outPath) (\(size)px, variant \(variant))")
