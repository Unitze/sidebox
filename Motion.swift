import SwiftUI

// Both panels use the same local coordinate system. Mirror only the finished path.
struct EdgeShape: Shape {
  static let width: CGFloat = 318
  static let duration = 0.30
  static let collapse = 0.215
  var progress: CGFloat
  let left: Bool
  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }

  // Width and body height measured at 20 ms intervals from right-open.mp4.
  // Interpolate each axis separately so the contents never stretch with the mask.
  static let widths: [CGFloat] = [8, 111, 167, 217, 257, 286, 314, 317, 317]
  static let heights: [CGFloat] = [
    68, 68, 94, 146, 222, 306, 442, 486, 516, 537, 550, 565, 568, 570, 571, 572,
  ]
  static func sample(_ values: [CGFloat], _ p: CGFloat) -> CGFloat {
    let x = min(CGFloat(values.count - 1), max(0, p) * 15)
    let i = Int(x)
    return values[i] + (values[min(i + 1, values.count - 1)] - values[i]) * (x - CGFloat(i))
  }
  func path(in rect: CGRect) -> Path {
    let x = Self.sample(Self.widths, progress) / 317
    let y = (Self.sample(Self.heights, progress) - 68) / 504
    let w = rect.width * x
    let h = 68 + (rect.height - 164) * y
    let a = rect.midY - h / 2
    let b = rect.midY + h / 2
    let r = min(w / 2, min(h / 2, 24 + 6 * y))
    let c = min(w - r, 46 * y * y)
    var path = Path()
    // Quarter circles meet both the screen edge and the panel with horizontal/vertical tangents.
    let k: CGFloat = 0.55228475
    path.move(to: CGPoint(x: 0, y: a - c))
    path.addCurve(
      to: CGPoint(x: c, y: a), control1: CGPoint(x: 0, y: a - c + k * c),
      control2: CGPoint(x: c - k * c, y: a))
    path.addLine(to: CGPoint(x: w - r, y: a))
    path.addCurve(
      to: CGPoint(x: w, y: a + r), control1: CGPoint(x: w - r + k * r, y: a),
      control2: CGPoint(x: w, y: a + r - k * r))
    path.addLine(to: CGPoint(x: w, y: b - r))
    path.addCurve(
      to: CGPoint(x: w - r, y: b), control1: CGPoint(x: w, y: b - r + k * r),
      control2: CGPoint(x: w - r + k * r, y: b))
    path.addLine(to: CGPoint(x: c, y: b))
    path.addCurve(
      to: CGPoint(x: 0, y: b + c), control1: CGPoint(x: c - k * c, y: b),
      control2: CGPoint(x: 0, y: b + c - k * c))
    path.closeSubpath()
    return left
      ? path : path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
  }
}

struct IconLocations: PreferenceKey {
  static let defaultValue: [String: Anchor<CGRect>] = [:]
  static func reduce(
    value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]
  ) {
    value.merge(nextValue()) { _, new in new }
  }
}

// Keep one instance of each icon above both scroll views. An icon can then travel
// across the gap between the app list and the horizontal strip without being clipped.
struct IconLayer: View {
  @ObservedObject var m: Model
  let locations: [String: Anchor<CGRect>]
  let viewport: Anchor<CGRect>?
  @Environment(\.accessibilityReduceMotion) var reduce
  var body: some View {
    GeometryReader { proxy in
      let bounds = CGRect(origin: .zero, size: proxy.size)
      let expanded = !m.expanded.isEmpty
      let list = viewport.map { proxy[$0] } ?? bounds
      let labels = locations.compactMapValues { anchor -> CGFloat? in
        let frame = proxy[anchor]
        guard list.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
        return frame.midY - bounds.midY
      }
      Color.clear.onChange(of: labels, initial: true) { _, current in
        if !expanded { m.appLabelPositions = current }
      }
      ForEach(m.apps) { app in
        if let y = m.departingLabels[app.bundle] {
          Text(app.title).lineLimit(1).frame(width: bounds.width - 112, alignment: .leading)
            .position(x: bounds.width / 2 - 4, y: bounds.midY + y).opacity(m.labelAlpha)
        }
        if let anchor = locations[app.bundle] {
          let frame = proxy[anchor]
          let inStrip = expanded && app.bundle != m.expanded
          let visible =
            inStrip
            ? (frame.midX >= 15 && frame.midX <= bounds.width - 15)
            : (expanded || list.contains(CGPoint(x: frame.midX, y: frame.midY)))
          Image(nsImage: app.icon).resizable().frame(width: 21, height: 21)
            .opacity(visible ? 1 : 0)
            .position(x: frame.midX, y: frame.midY)
            .animation(
              reduce ? nil : .timingCurve(0.22, 0.56, 0.25, 1, duration: 0.36), value: m.expanded)
        }
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
