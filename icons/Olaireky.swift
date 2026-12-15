// Draws Olaireky's icon: an open ledger (台帳) of the traffic. On the left
// page, rows of received (blue) and sent (orange) bars, largest first, as
// the window lists the apps; on the right, the bytes over time. A ribbon
// marks the place. On a dark rounded square.
// From Olaireky (wainohito/olaireky, macos/icon/make-icon.swift), for
// Gershwin, with its shadows inside the picture.
// Run here, on a Mac:  swift Olaireky.swift   → ../Olaireky/Olaireky.png
import AppKit

let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
	NSColor(srgbRed: r, green: g, blue: b, alpha: a).cgColor
}
func gradient(_ a: CGColor, _ b: CGColor) -> CGGradient {
	CGGradient(colorsSpace: rgb, colors: [a, b] as CFArray, locations: [0, 1])!
}

// The window's colours (Palette): received, sent.
let blue = color(0.16, 0.47, 0.96)
let orange = color(0.98, 0.58, 0.16)
let paper = color(0.99, 0.98, 0.95)
let rule = color(0.62, 0.70, 0.80, 0.55)

/// A page: its outer edge at x0, the spine at 512; the top and bottom bow
/// down toward the spine, as an open book's.
func page(left: Bool, inset: CGFloat = 0, drop: CGFloat = 0) -> CGPath {
	let s: CGFloat = left ? 1 : -1
	let outer = 512 - s * (290 - inset)
	let top: CGFloat = 742 - drop, bottom: CGFloat = 282 - drop
	let p = CGMutablePath()
	p.move(to: CGPoint(x: outer, y: bottom))
	p.addLine(to: CGPoint(x: outer, y: top))
	p.addQuadCurve(to: CGPoint(x: 512, y: top - 26), control: CGPoint(x: 512 - s * 120, y: top + 18))
	p.addLine(to: CGPoint(x: 512, y: bottom - 22))
	p.addQuadCurve(to: CGPoint(x: outer, y: bottom), control: CGPoint(x: 512 - s * 120, y: bottom + 6))
	p.closeSubpath()
	return p
}

func draw(_ px: Int, tile: Bool = true) -> Data {
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
		samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
	let c = NSGraphicsContext.current!.cgContext
	c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
	// Shadows are in pixels, not in the 1024 square: Core Graphics does not
	// scale them with the drawing.
	let unit = CGFloat(px) / 1024
	// Small, fewer and bolder rows: the details would only blur.
	let small = px <= 64

	if tile {
		// macOS's rounded square (824 of 1024), dark, with a light shadow: as WhiteGate Lite's.
		let sq = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
		c.saveGState()
		c.setShadow(offset: CGSize(width: 0 * unit, height: -4 * unit), blur: 8 * unit, color: color(0, 0, 0, 0.25))
		c.addPath(sq); c.setFillColor(color(0, 0, 0)); c.fillPath()
		c.restoreGState()
		c.saveGState()
		c.addPath(sq); c.clip()
		c.drawLinearGradient(gradient(color(0.20, 0.25, 0.33), color(0.07, 0.10, 0.16)),
			start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
		c.restoreGState()
	}

	// The cover: blue, a little larger than the pages, lit from the upper left.
	let cover = CGMutablePath()
	cover.move(to: CGPoint(x: 196, y: 250))
	cover.addLine(to: CGPoint(x: 196, y: 760))
	cover.addQuadCurve(to: CGPoint(x: 512, y: 736), control: CGPoint(x: 380, y: 790))
	cover.addQuadCurve(to: CGPoint(x: 828, y: 760), control: CGPoint(x: 644, y: 790))
	cover.addLine(to: CGPoint(x: 828, y: 250))
	cover.addQuadCurve(to: CGPoint(x: 512, y: 226), control: CGPoint(x: 644, y: 262))
	cover.addQuadCurve(to: CGPoint(x: 196, y: 250), control: CGPoint(x: 380, y: 262))
	cover.closeSubpath()
	c.saveGState()
	c.setShadow(offset: CGSize(width: 0 * unit, height: -14 * unit), blur: 28 * unit, color: color(0, 0, 0, 0.5))
	c.addPath(cover); c.setFillColor(color(0.10, 0.27, 0.62)); c.fillPath()
	c.restoreGState()
	c.saveGState()
	c.addPath(cover); c.clip()
	c.drawLinearGradient(gradient(color(0.22, 0.48, 0.92), color(0.09, 0.25, 0.58)),
		start: CGPoint(x: 260, y: 780), end: CGPoint(x: 760, y: 230), options: [])
	c.restoreGState()

	// The pages: the edges of those beneath, then the open two.
	for left in [true, false] {
		for (i, shade) in [0.80, 0.88].enumerated() {
			c.addPath(page(left: left, inset: CGFloat(6 - i * 3), drop: CGFloat(14 - i * 7)))
			c.setFillColor(color(shade, shade - 0.02, shade - 0.07)); c.fillPath()
		}
		c.saveGState()
		c.addPath(page(left: left)); c.clip()
		c.setFillColor(paper); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
		// Into the spine, the page curves away: darker.
		let s: CGFloat = left ? 1 : -1
		c.drawLinearGradient(gradient(color(0.35, 0.30, 0.20, 0.0), color(0.35, 0.30, 0.20, 0.28)),
			start: CGPoint(x: 512 - s * 90, y: 0), end: CGPoint(x: 512, y: 0), options: [])
		c.restoreGState()
	}

	// The left page: the rows, ruled, each a received and a sent bar.
	let rows: [(rx: CGFloat, tx: CGFloat)] = small
		? [(150, 50), (100, 30), (60, 20)]
		: [(160, 46), (124, 60), (100, 30), (76, 34), (56, 22), (40, 18)]
	let top: CGFloat = small ? 640 : 664, step: CGFloat = small ? 118 : 66
	let barH: CGFloat = small ? 56 : 26
	c.saveGState()
	c.addPath(page(left: true)); c.clip()
	for (i, r) in rows.enumerated() {
		let y = top - CGFloat(i) * step
		if !small {
			c.setFillColor(rule)
			c.fill(CGRect(x: 236, y: y - 22, width: 262, height: 3))
		}
		let x: CGFloat = small ? 250 : 256
		c.setFillColor(blue)
		c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: r.rx, height: barH), cornerWidth: barH / 2.5, cornerHeight: barH / 2.5, transform: nil))
		c.fillPath()
		c.setFillColor(orange)
		c.addPath(CGPath(roundedRect: CGRect(x: x + r.rx - 2, y: y, width: r.tx, height: barH), cornerWidth: barH / 2.5, cornerHeight: barH / 2.5, transform: nil))
		c.fillPath()
	}
	c.restoreGState()

	// The right page: the bytes over time, a column a slot, on ruled lines.
	c.saveGState()
	c.addPath(page(left: false)); c.clip()
	// Clear of the ribbon (by the spine) and of the page's outer edge.
	let cols: [CGFloat] = small ? [0.35, 0.8, 0.5, 1.0] : [0.3, 0.55, 0.4, 0.85, 0.6, 1.0]
	let base: CGFloat = small ? 330 : 372, height: CGFloat = small ? 330 : 300
	let x0: CGFloat = small ? 552 : 602, w: CGFloat = small ? 44 : 24, gap: CGFloat = small ? 14 : 9
	if !small {
		for i in 0..<6 {
			c.setFillColor(rule)
			c.fill(CGRect(x: 528, y: top - 22 - CGFloat(i) * step, width: 262, height: 3))
		}
	}
	for (i, h) in cols.enumerated() {
		c.setFillColor(i == cols.count - 1 ? orange : blue)
		c.addPath(CGPath(roundedRect: CGRect(x: x0 + CGFloat(i) * (w + gap), y: base, width: w, height: h * height),
			cornerWidth: w / 3, cornerHeight: w / 3, transform: nil))
		c.fillPath()
	}
	c.restoreGState()

	// The ribbon, from the spine's top over the right page and out below.
	if !small {
		let rib = CGMutablePath()
		let rx: CGFloat = 540, rw: CGFloat = 40
		rib.move(to: CGPoint(x: rx, y: 760))
		rib.addLine(to: CGPoint(x: rx + rw, y: 760))
		rib.addLine(to: CGPoint(x: rx + rw, y: 176))
		rib.addLine(to: CGPoint(x: rx + rw / 2, y: 204))
		rib.addLine(to: CGPoint(x: rx, y: 176))
		rib.closeSubpath()
		c.saveGState()
		c.setShadow(offset: CGSize(width: -4 * unit, height: -6 * unit), blur: 10 * unit, color: color(0, 0, 0, 0.3))
		c.addPath(rib); c.setFillColor(color(0.86, 0.22, 0.20)); c.fillPath()
		c.restoreGState()
		c.saveGState()
		c.addPath(rib); c.clip()
		c.drawLinearGradient(gradient(color(0.95, 0.35, 0.30), color(0.72, 0.14, 0.14)),
			start: CGPoint(x: rx, y: 760), end: CGPoint(x: rx + rw, y: 176), options: [])
		c.restoreGState()
	}

	NSGraphicsContext.restoreGraphicsState()
	return rep.representation(using: .png, properties: [:])!
}

func write(_ d: Data, _ path: String) {
	try! d.write(to: URL(fileURLWithPath: path))
}
write(draw(128), "../Olaireky/Olaireky.png")
