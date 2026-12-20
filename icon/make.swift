// Draws the Walls app icon (1024px): blue sky, mountains, sun, red map pin.
import AppKit
let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S), flipped: false) { _ in
  let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
  tile.addClip()
  NSGradient(colors: [NSColor(red: 0.18, green: 0.45, blue: 0.95, alpha: 1), NSColor(red: 0.55, green: 0.80, blue: 1, alpha: 1)])!
    .draw(in: tile, angle: -90)
  NSColor(red: 1, green: 0.85, blue: 0.35, alpha: 1).setFill()
  NSBezierPath(ovalIn: NSRect(x: 600, y: 600, width: 170, height: 170)).fill()
  func mountain(_ pts: [(CGFloat, CGFloat)], _ c: NSColor) {
    let p = NSBezierPath(); p.move(to: NSPoint(x: pts[0].0, y: pts[0].1)); pts.dropFirst().forEach { p.line(to: NSPoint(x: $0.0, y: $0.1)) }
    p.close(); c.setFill(); p.fill()
  }
  mountain([(100, 100), (100, 420), (330, 640), (560, 380), (924, 100)], NSColor(red: 0.20, green: 0.52, blue: 0.42, alpha: 1))
  mountain([(300, 100), (640, 520), (924, 300), (924, 100)], NSColor(red: 0.12, green: 0.38, blue: 0.32, alpha: 1))
  // map pin
  let pin = NSBezierPath()
  pin.move(to: NSPoint(x: 512, y: 230))
  pin.curve(to: NSPoint(x: 400, y: 520), controlPoint1: NSPoint(x: 470, y: 330), controlPoint2: NSPoint(x: 400, y: 420))
  pin.appendArc(withCenter: NSPoint(x: 512, y: 520), radius: 112, startAngle: 180, endAngle: 0, clockwise: true)
  pin.curve(to: NSPoint(x: 512, y: 230), controlPoint1: NSPoint(x: 624, y: 420), controlPoint2: NSPoint(x: 554, y: 330))
  NSShadow().then { $0.shadowBlurRadius = 24; $0.shadowOffset = NSSize(width: 0, height: -8); $0.shadowColor = .black.withAlphaComponent(0.35); $0.set() }
  NSColor(red: 0.93, green: 0.22, blue: 0.20, alpha: 1).setFill(); pin.fill()
  NSShadow().set()
  NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 462, y: 470, width: 100, height: 100)).fill()
  return true
}
extension NSShadow { func then(_ f: (NSShadow) -> Void) -> NSShadow { f(self); return self } }
let set = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (px, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"),
                   (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  img.draw(in: NSRect(x: 0, y: 0, width: px, height: px)); NSGraphicsContext.restoreGraphicsState()
  try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(name).png"))
}
