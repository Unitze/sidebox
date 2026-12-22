import AppKit

enum MenuIcon {
  static func make() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      guard let c = NSGraphicsContext.current?.cgContext else { return false }
      c.saveGState()
      defer { c.restoreGState() }
      c.setFillColor(NSColor.black.cgColor)
      c.addPath(CGPath(roundedRect: CGRect(x: 1, y: 1, width: 16, height: 16),
                       cornerWidth: 4, cornerHeight: 4, transform: nil))
      c.fillPath()
      // Cut the two panels out of the template so the menu background shows through.
      c.setBlendMode(.clear)
      for _ in 0..<2 {
        c.move(to: CGPoint(x: 0, y: 15))
        c.addLine(to: CGPoint(x: 1, y: 15))
        c.addCurve(to: CGPoint(x: 2.5, y: 14), control1: CGPoint(x: 1.2, y: 14.3),
                   control2: CGPoint(x: 1.7, y: 14))
        c.addLine(to: CGPoint(x: 10, y: 14))
        c.addArc(center: CGPoint(x: 10, y: 12), radius: 2, startAngle: .pi / 2,
                 endAngle: -.pi / 2, clockwise: true)
        c.addLine(to: CGPoint(x: 3, y: 10))
        c.addCurve(to: CGPoint(x: 1, y: 8), control1: CGPoint(x: 1.7, y: 10),
                   control2: CGPoint(x: 1, y: 9.3))
        c.addLine(to: CGPoint(x: 0, y: 8))
        c.fillPath()
        c.translateBy(x: 18, y: 18)
        c.rotate(by: .pi)
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Sidebox"
    return image
  }
}
