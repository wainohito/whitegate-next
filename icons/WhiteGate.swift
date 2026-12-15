// Draws WhiteGate's icon: a green shield with W over G in it, whitish.
// From WhiteGate (wainohito/whitegate, macos/icon/make-icon.swift), for
// Gershwin: the shield alone, with its shadow inside the picture.
// Run here, on a Mac:  swift WhiteGate.swift   → ../WhiteGate/WhiteGate.png
import AppKit

let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
	NSColor(srgbRed: r, green: g, blue: b, alpha: a).cgColor
}

/// The shield, in a 1024 square.
func shield() -> CGPath {
	let p = CGMutablePath()
	p.move(to: CGPoint(x: 512, y: 872))
	p.addQuadCurve(to: CGPoint(x: 790, y: 790), control: CGPoint(x: 660, y: 872))
	p.addLine(to: CGPoint(x: 790, y: 560))
	p.addCurve(to: CGPoint(x: 512, y: 140), control1: CGPoint(x: 790, y: 320), control2: CGPoint(x: 650, y: 200))
	p.addCurve(to: CGPoint(x: 234, y: 560), control1: CGPoint(x: 374, y: 200), control2: CGPoint(x: 234, y: 320))
	p.addLine(to: CGPoint(x: 234, y: 790))
	p.addQuadCurve(to: CGPoint(x: 512, y: 872), control: CGPoint(x: 364, y: 872))
	p.closeSubpath()
	return p
}

func draw(_ px: Int, tile: Bool, mark: String = mark) -> Data {
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
		samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
	let c = NSGraphicsContext.current!.cgContext
	c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
	// Shadows are in pixels, not in the 1024 square: Core Graphics does not
	// scale them with the drawing.
	let unit = CGFloat(px) / 1024

	if tile {
		// macOS's rounded square (824 of 1024), dark, with a light shadow.
		let sq = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
		c.saveGState()
		c.setShadow(offset: CGSize(width: 0 * unit, height: -4 * unit), blur: 8 * unit, color: color(0, 0, 0, 0.25))
		c.addPath(sq); c.setFillColor(color(0, 0, 0)); c.fillPath()
		c.restoreGState()
		c.saveGState()
		c.addPath(sq); c.clip()
		c.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [color(0.20, 0.25, 0.33), color(0.07, 0.10, 0.16)] as CFArray, locations: [0, 1])!,
			start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
		c.restoreGState()
		// The shield a little smaller, inside the square.
		c.translateBy(x: 512, y: 512); c.scaleBy(x: 0.86, y: 0.86); c.translateBy(x: -512, y: -500)
	}

	let sh = shield()
	// Its shadow, then the green, lit from the upper left; the right half darker.
	c.saveGState()
	c.setShadow(offset: CGSize(width: 0 * unit, height: -5 * unit), blur: 10 * unit, color: color(0, 0, 0, 0.3))
	c.addPath(sh); c.setFillColor(color(0.08, 0.42, 0.27)); c.fillPath()
	c.restoreGState()
	c.saveGState()
	c.addPath(sh); c.clip()
	c.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [color(0.38, 0.85, 0.55), color(0.09, 0.52, 0.32)] as CFArray, locations: [0, 1])!,
		start: CGPoint(x: 300, y: 880), end: CGPoint(x: 700, y: 140), options: [])
	c.setFillColor(color(0, 0.08, 0.04, 0.16))
	c.fill(CGRect(x: 512, y: 0, width: 512, height: 1024))
	c.restoreGState()
	// A white rim inside its edge.
	c.saveGState()
	c.translateBy(x: 512, y: 512); c.scaleBy(x: 0.88, y: 0.88); c.translateBy(x: -512, y: -505)
	c.addPath(sh); c.setStrokeColor(color(1, 1, 1, 0.9)); c.setLineWidth(22); c.strokePath()
	c.restoreGState()

	if mark == "stack" || mark == "gate-stack" {
		drawStackedWG(c)
	}
	if mark == "stack" {
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])!
	}
	if mark == "wg" {
		drawWG(c)
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])!
	}

	// The gate: an arched opening with a portcullis (bars ending in points).
	let white = color(1, 1, 1)
	let left: CGFloat = 372, right: CGFloat = 652, base: CGFloat = 300, spring: CGFloat = 560
	let r = (right - left) / 2, mid = (left + right) / 2
	let arch = CGMutablePath()
	arch.move(to: CGPoint(x: left, y: base))
	arch.addLine(to: CGPoint(x: left, y: spring))
	arch.addArc(center: CGPoint(x: mid, y: spring), radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
	arch.addLine(to: CGPoint(x: right, y: base))
	c.saveGState()
	c.addPath(arch); c.setStrokeColor(white); c.setLineWidth(34); c.setLineJoin(.round); c.strokePath()
	// Bars, inside the opening only.
	c.addPath(arch); c.closePath(); c.clip()
	c.setStrokeColor(white)
	c.setLineWidth(22)
	for i in 1...4 {
		let x = left + (right - left) * CGFloat(i) / 5
		c.move(to: CGPoint(x: x, y: base + 90)); c.addLine(to: CGPoint(x: x, y: 760)); c.strokePath()
		// Its foot sharpened to a point, as a portcullis's (not an arrowhead).
		c.setFillColor(white)
		c.move(to: CGPoint(x: x - 11, y: base + 92)); c.addLine(to: CGPoint(x: x + 11, y: base + 92))
		c.addLine(to: CGPoint(x: x, y: base + 40)); c.closePath(); c.fillPath()
	}
	for y in [base + 150, base + 290] {
		c.move(to: CGPoint(x: left, y: y)); c.addLine(to: CGPoint(x: right, y: y)); c.strokePath()
	}
	c.restoreGState()

	NSGraphicsContext.restoreGraphicsState()
	return rep.representation(using: .png, properties: [:])!
}

/// The letters W and G, drawn as lines (no font: a font's licence might not
/// allow it in an icon given away with the Linux version).
func drawWG(_ c: CGContext) {
	c.saveGState()
	c.setStrokeColor(color(1, 1, 1))
	c.setLineWidth(46)
	c.setLineCap(.round)
	c.setLineJoin(.round)
	// W
	c.move(to: CGPoint(x: 330, y: 616))
	c.addLine(to: CGPoint(x: 370, y: 410))
	c.addLine(to: CGPoint(x: 412, y: 548))
	c.addLine(to: CGPoint(x: 454, y: 410))
	c.addLine(to: CGPoint(x: 494, y: 616))
	c.strokePath()
	// G
	let center = CGPoint(x: 610, y: 513), r: CGFloat = 100
	c.addArc(center: center, radius: r, startAngle: 50 * .pi / 180, endAngle: -2 * .pi / 180, clockwise: false)
	c.addLine(to: CGPoint(x: 624, y: center.y - r * sin(2 * .pi / 180)))
	c.strokePath()
	c.restoreGState()
}

/// W over G, bold and square (as a gothic face), a little lighter than the
/// shield: there, but not in the way.
func drawStackedWG(_ c: CGContext, alpha: CGFloat = stackAlpha) {
	c.saveGState()
	// Drawn solid, then laid on at once: where strokes meet is no lighter.
	c.setAlpha(alpha)
	c.beginTransparencyLayer(auxiliaryInfo: nil)
	c.setStrokeColor(color(1, 1, 1))
	c.setLineWidth(66)
	c.setLineCap(.butt)
	c.setLineJoin(.miter)
	c.setMiterLimit(4)
	// W, above: its feet pointed (the first drawing, kept).
	c.move(to: CGPoint(x: 398, y: 766))
	c.addLine(to: CGPoint(x: 440, y: 572))
	c.addLine(to: CGPoint(x: 512, y: 714))
	c.addLine(to: CGPoint(x: 584, y: 572))
	c.addLine(to: CGPoint(x: 626, y: 766))
	c.strokePath()
	// G, below: the bowl round to its middle on the right, then the bar in.
	let center = CGPoint(x: 512, y: 416), r: CGFloat = 96
	c.addArc(center: center, radius: r, startAngle: 38 * .pi / 180, endAngle: 0, clockwise: false)
	c.strokePath()
	c.setFillColor(color(1, 1, 1))
	c.fill(CGRect(x: 520, y: center.y - 6, width: r + 33 - 8, height: 58)) // a little into the bowl: no seam
	c.fill(CGRect(x: center.x + r - 33, y: center.y - 54, width: 66, height: 52))
	c.endTransparencyLayer()
	c.restoreGState()
}

let mark = CommandLine.arguments.dropFirst().first.flatMap { $0.hasPrefix("-") ? nil : $0 } ?? "stack"
/// How white the stacked letters are (0: not there, 1: white).
var stackAlpha: CGFloat = 0.45

func write(_ d: Data, _ path: String) {
	try! d.write(to: URL(fileURLWithPath: path))
}
write(draw(128, tile: false), "../WhiteGate/WhiteGate.png")
