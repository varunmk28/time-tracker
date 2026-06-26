import Foundation
import CoreGraphics
import ImageIO
import CoreText

// Renders the app icon (blue gradient clock + circular "refresh" arrow + speed
// dashes + clock hands) to a 1024x1024 PNG. Run via build.sh / make-icon.sh.

let S = 1024
let Sf = CGFloat(S)
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("ctx")
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r/255, green: g/255, blue: b/255, alpha: a)
}

let blueLight = rgb(80, 150, 250)
let blueDark  = rgb(33, 99, 235)
let blueMid   = rgb(51, 122, 246)
let tickBlue  = rgb(170, 201, 251)

let center = CGPoint(x: Sf/2, y: Sf/2)
func deg(_ d: CGFloat) -> CGFloat { d * .pi / 180 }
func pt(angle a: CGFloat, radius r: CGFloat) -> CGPoint {
    CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
}

// --- Background: white rounded squircle (corners stay transparent) ---
let bgPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: Sf, height: Sf),
                    cornerWidth: Sf * 0.225, cornerHeight: Sf * 0.225, transform: nil)
ctx.addPath(bgPath)
ctx.setFillColor(rgb(255, 255, 255))
ctx.fillPath()

let Rring: CGFloat = 322       // centerline radius of the ring
let ringW: CGFloat = 88

// --- Main ring arc (open on the right between ~1:30 and ~4:00) ---
// Math angles: 3 o'clock = 0°, 12 = 90°, 9 = 180°, 6 = 270°.
// Solid from 48° going CCW around to 322° -> leaves the right wedge open.
func gradientStroke(_ path: CGPath, width: CGFloat, cap: CGLineCap) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(width)
    ctx.setLineCap(cap)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let grad = CGGradient(colorsSpace: cs, colors: [blueLight, blueDark] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: Sf), end: CGPoint(x: 0, y: 0), options: [])
    ctx.restoreGState()
}

let arc = CGMutablePath()
arc.addArc(center: center, radius: Rring, startAngle: deg(48), endAngle: deg(322),
           clockwise: false)
gradientStroke(arc, width: ringW, cap: .round)

// --- Arrowhead at the lower-right terminus (~322°/-38°), pointing clockwise/out ---
let headAngle = deg(322)
let headTip = pt(angle: deg(312), radius: Rring + 6)        // outward/down
let tail = pt(angle: headAngle, radius: Rring)
// Build a triangle around the ring end.
let perp = CGPoint(x: cos(headAngle + .pi/2), y: sin(headAngle + .pi/2))
let along = CGPoint(x: cos(headAngle), y: sin(headAngle))
let span: CGFloat = ringW * 1.05
let back: CGFloat = ringW * 1.25
let p1 = CGPoint(x: tail.x + perp.x * span, y: tail.y + perp.y * span)
let p2 = CGPoint(x: tail.x - perp.x * span, y: tail.y - perp.y * span)
let p3 = CGPoint(x: headTip.x + along.x * back, y: headTip.y + along.y * back)
let tri = CGMutablePath()
tri.move(to: p1); tri.addLine(to: p2); tri.addLine(to: p3); tri.closeSubpath()
ctx.saveGState()
ctx.addPath(tri); ctx.clip()
let g2 = CGGradient(colorsSpace: cs, colors: [blueLight, blueMid] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(g2, start: CGPoint(x: 0, y: Sf), end: CGPoint(x: 0, y: 0), options: [])
ctx.restoreGState()

// --- Three speed dashes in the open wedge (upper right), fading outward ---
let dashSpecs: [(angle: CGFloat, radius: CGFloat, len: CGFloat, alpha: CGFloat)] = [
    (deg(42), Rring,      ringW * 1.05, 1.0),
    (deg(33), Rring + 36, ringW * 0.9,  0.6),
    (deg(25), Rring + 70, ringW * 0.78, 0.38)
]
for d in dashSpecs {
    let p = pt(angle: d.angle, radius: d.radius)
    ctx.saveGState()
    ctx.translateBy(x: p.x, y: p.y)
    ctx.rotate(by: d.angle + .pi/2)   // tangential orientation
    let w: CGFloat = ringW * 0.62
    let rect = CGRect(x: -d.len/2, y: -w/2, width: d.len, height: w)
    let rp = CGPath(roundedRect: rect, cornerWidth: w/2, cornerHeight: w/2, transform: nil)
    ctx.addPath(rp)
    ctx.setFillColor(blueMid.copy(alpha: d.alpha) ?? blueMid)
    ctx.fillPath()
    ctx.restoreGState()
}

// --- Hour ticks at 12 / 3 / 6 / 9 ---
let tickR = Rring - ringW/2 - 78
for a in [deg(90), deg(0), deg(270), deg(180)] {
    let p = pt(angle: a, radius: tickR)
    ctx.saveGState()
    ctx.translateBy(x: p.x, y: p.y)
    ctx.rotate(by: a)
    let len: CGFloat = 50, w: CGFloat = 20
    let rect = CGRect(x: -len/2, y: -w/2, width: len, height: w)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: w/2, cornerHeight: w/2, transform: nil))
    ctx.setFillColor(tickBlue)
    ctx.fillPath()
    ctx.restoreGState()
}

// --- Clock hands: hour up (12), minute to ~4:30 (down-right) ---
func hand(angle a: CGFloat, length: CGFloat, width: CGFloat, color: CGColor) {
    let end = pt(angle: a, radius: length)
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.move(to: center)
    ctx.addLine(to: end)
    ctx.strokePath()
    ctx.restoreGState()
}
hand(angle: deg(90), length: 150, width: 34, color: blueDark)    // hour -> 12
hand(angle: deg(-52), length: 215, width: 34, color: blueDark)   // minute -> ~4:30

// center hub
ctx.setFillColor(blueDark)
ctx.addPath(CGPath(ellipseIn: CGRect(x: center.x - 30, y: center.y - 30, width: 60, height: 60), transform: nil))
ctx.fillPath()
ctx.setFillColor(rgb(255, 255, 255))
ctx.addPath(CGPath(ellipseIn: CGRect(x: center.x - 12, y: center.y - 12, width: 24, height: 24), transform: nil))
ctx.fillPath()

// --- Write PNG ---
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1]
    : "Sources/Rize/Resources/AppIcon.png"
guard let img = ctx.makeImage() else { fatalError("img") }
let url = URL(fileURLWithPath: outPath) as CFURL
guard let dest = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil) else {
    fatalError("dest")
}
CGImageDestinationAddImage(dest, img, nil)
if CGImageDestinationFinalize(dest) {
    print("wrote \(outPath)")
} else {
    fatalError("finalize failed")
}
