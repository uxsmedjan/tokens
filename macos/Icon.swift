// Draw both the application icon and the template used in the menu bar.
import AppKit

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let resources = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

func png(at url: URL, pixels: Int, draw: (CGContext) -> Void) throws {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    draw(context.cgContext)
    NSGraphicsContext.current = nil
    try image.representation(using: .png, properties: [:])!.write(to: url)
}

// Two closed contours on a 36-unit grid. Their gap forms the owl's eyes.
func owl(in context: CGContext, rect: CGRect, template: Bool) {
    context.saveGState()
    defer { context.restoreGState() }
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: rect.width / 36, y: -rect.height / 36)

    let brow = NSBezierPath()
    brow.move(to: NSPoint(x: 1, y: 4))
    brow.line(to: NSPoint(x: 18, y: 12))
    brow.line(to: NSPoint(x: 35, y: 4))
    brow.line(to: NSPoint(x: 35, y: 10))
    brow.line(to: NSPoint(x: 21, y: 16.5))
    brow.line(to: NSPoint(x: 18, y: 23))
    brow.line(to: NSPoint(x: 15, y: 16.5))
    brow.line(to: NSPoint(x: 1, y: 10))
    brow.close()

    let mask = NSBezierPath()
    mask.move(to: NSPoint(x: 1, y: 14))
    mask.line(to: NSPoint(x: 7.5, y: 17))
    mask.curve(to: NSPoint(x: 16.3, y: 23.8), controlPoint1: NSPoint(x: 8, y: 21),
               controlPoint2: NSPoint(x: 11.5, y: 23))
    mask.line(to: NSPoint(x: 18, y: 26.8))
    mask.line(to: NSPoint(x: 19.7, y: 23.8))
    mask.curve(to: NSPoint(x: 28.5, y: 17), controlPoint1: NSPoint(x: 24.5, y: 23),
               controlPoint2: NSPoint(x: 28, y: 21))
    mask.line(to: NSPoint(x: 35, y: 14))
    mask.curve(to: NSPoint(x: 18, y: 33), controlPoint1: NSPoint(x: 34, y: 24),
               controlPoint2: NSPoint(x: 26, y: 28))
    mask.curve(to: NSPoint(x: 1, y: 14), controlPoint1: NSPoint(x: 10, y: 28),
               controlPoint2: NSPoint(x: 2, y: 24))
    mask.close()

    if template {
        NSColor.black.setFill()
        brow.fill()
        mask.fill()
    } else {
        let pale = NSColor(srgbRed: 0.83, green: 0.99, blue: 0.93, alpha: 1)
        let mint = NSColor(srgbRed: 0.62, green: 0.91, blue: 0.81, alpha: 1)
        let jade = NSColor(srgbRed: 0.30, green: 0.72, blue: 0.62, alpha: 1)
        NSGradient(starting: pale, ending: mint)!.draw(in: brow, angle: 90)
        NSGradient(starting: mint, ending: jade)!.draw(in: mask, angle: 90)
    }
}

for scale in [1, 2] {
    let suffix = scale == 2 ? "@2x" : ""
    let menu = resources.appendingPathComponent("OwlTemplate\(suffix).png")
    try png(at: menu, pixels: 18 * scale) { context in
        let size = CGFloat(18 * scale)
        owl(in: context, rect: CGRect(x: 0, y: 0, width: size, height: size), template: true)
    }

    for base in [16, 32, 128, 256, 512] {
        let size = base * scale
        let url = iconset.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        try png(at: url, pixels: size) { context in
            context.scaleBy(x: CGFloat(size)/1024, y: CGFloat(size)/1024)
            let back = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840),
                                    xRadius: 185, yRadius: 185)
            NSGradient(starting: NSColor(white: 0.045, alpha: 1), ending: NSColor(white: 0.17, alpha: 1))!
                .draw(in: back, angle: 90)
            NSColor(white: 1, alpha: 0.14).setStroke()
            back.lineWidth = 6
            back.stroke()
            owl(in: context, rect: CGRect(x: 212, y: 207, width: 600, height: 600), template: false)
        }
    }
}
