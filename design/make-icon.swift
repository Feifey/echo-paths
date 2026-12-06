import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Echo Paths app icon options. 1024 x 1024, full bleed (iOS rounds the corners).
let S: CGFloat = 1024
let yellow = CGColor(srgbRed: 1.0, green: 0.84, blue: 0.04, alpha: 1)   // iOS dark-mode yellow #FFD60A
let black = CGColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1)

func context(_ size: CGFloat) -> CGContext {
    CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}

/// A dotted path (footsteps / pings) curving up to a saved place. Dots shrink with distance.
func pathToPlace(_ c: CGContext) {
    c.setFillColor(black); c.fill(CGRect(x: 0, y: 0, width: S, height: S))
    let p0 = CGPoint(x: 430, y: 120), p1 = CGPoint(x: 150, y: 330), p2 = CGPoint(x: 840, y: 470), p3 = CGPoint(x: 512, y: 660)
    func bez(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x,
                       y: u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y)
    }
    c.setFillColor(yellow)
    // Even spacing along the curve (arc length), so the dots read as steady steps.
    let samples = (0...400).map { bez(CGFloat($0) / 400) }
    var lengths: [CGFloat] = [0]
    for i in 1..<samples.count { lengths.append(lengths[i - 1] + hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y)) }
    let n = 7
    for i in 0..<n {
        let f = CGFloat(i) / CGFloat(n - 1)
        let goal = lengths.last! * f
        let p = samples[lengths.firstIndex { $0 >= goal } ?? samples.count - 1]
        let r = 54 - 28 * f
        c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
    let target = CGPoint(x: 512, y: 830)
    c.setStrokeColor(yellow); c.setLineWidth(40)
    c.strokeEllipse(in: CGRect(x: target.x - 104, y: target.y - 104, width: 208, height: 208))
    c.fillEllipse(in: CGRect(x: target.x - 42, y: target.y - 42, width: 84, height: 84))
}

/// Sound ripples around a direction arrow: "sound shows the way".
func rippleArrow(_ c: CGContext) {
    c.setFillColor(black); c.fill(CGRect(x: 0, y: 0, width: S, height: S))
    let o = CGPoint(x: S / 2, y: S / 2)
    for (r, a) in [(250.0, 1.0), (370.0, 0.6), (490.0, 0.32)] {
        c.setStrokeColor(yellow.copy(alpha: a)!); c.setLineWidth(38)
        c.strokeEllipse(in: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r))
    }
    c.setFillColor(yellow)
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: o.x, y: o.y + 170))
    arrow.addLine(to: CGPoint(x: o.x + 130, y: o.y + 10))
    arrow.addLine(to: CGPoint(x: o.x + 46, y: o.y + 10))
    arrow.addLine(to: CGPoint(x: o.x + 46, y: o.y - 160))
    arrow.addLine(to: CGPoint(x: o.x - 46, y: o.y - 160))
    arrow.addLine(to: CGPoint(x: o.x - 46, y: o.y + 10))
    arrow.addLine(to: CGPoint(x: o.x - 130, y: o.y + 10))
    arrow.closeSubpath()
    c.addPath(arrow); c.fillPath()
}

/// A saved place at the top "calls" with arcs travelling toward the person below.
func placeCalling(_ c: CGContext) {
    c.setFillColor(black); c.fill(CGRect(x: 0, y: 0, width: S, height: S))
    let target = CGPoint(x: S / 2, y: 760)
    c.setStrokeColor(yellow); c.setFillColor(yellow)
    c.setLineWidth(46)
    c.strokeEllipse(in: CGRect(x: target.x - 120, y: target.y - 120, width: 240, height: 240))
    c.fillEllipse(in: CGRect(x: target.x - 52, y: target.y - 52, width: 104, height: 104))
    c.setLineCap(.round)
    for (r, w) in [(230.0, 54.0), (340.0, 50.0), (450.0, 46.0)] {
        c.setLineWidth(w)
        c.addArc(center: target, radius: r, startAngle: -.pi * 0.68, endAngle: -.pi * 0.32, clockwise: false)
        c.strokePath()
    }
    c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    c.fillEllipse(in: CGRect(x: S / 2 - 62, y: 120, width: 124, height: 124))
}

func save(_ image: CGImage, _ path: String) {
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let out = CommandLine.arguments[1]
var images: [CGImage] = []
for (i, draw) in [pathToPlace, rippleArrow, placeCalling].enumerated() {
    let c = context(S); draw(c)
    let img = c.makeImage()!
    save(img, "\(out)/icon-\(["A", "B", "C"][i]).png")
    images.append(img)
}

// Preview sheet: the three options at home-screen-like scale with rounded corners, on gray.
let tile: CGFloat = 360, gap: CGFloat = 60
let W = tile * 3 + gap * 4, H = tile + gap * 2
let sheet = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
sheet.setFillColor(CGColor(srgbRed: 0.55, green: 0.6, blue: 0.68, alpha: 1))
sheet.fill(CGRect(x: 0, y: 0, width: W, height: H))
for (i, img) in images.enumerated() {
    let r = CGRect(x: gap + CGFloat(i) * (tile + gap), y: gap, width: tile, height: tile)
    sheet.saveGState()
    sheet.addPath(CGPath(roundedRect: r, cornerWidth: tile * 0.225, cornerHeight: tile * 0.225, transform: nil))
    sheet.clip()
    sheet.draw(img, in: r)
    sheet.restoreGState()
}
save(sheet.makeImage()!, "\(out)/icon-options.png")
