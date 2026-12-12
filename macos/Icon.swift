// Draw the three layers from the dashboard mark at each macOS icon resolution.
import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(size)/1024, y: CGFloat(size)/1024)
        let back = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840),
                                xRadius: 185, yRadius: 185)
        NSGradient(starting: NSColor(white: 0.045, alpha: 1), ending: NSColor(white: 0.17, alpha: 1))!
            .draw(in: back, angle: 90)
        NSColor(white: 1, alpha: 0.14).setStroke()
        back.lineWidth = 6
        back.stroke()
        for level in 0...2 {
            let y = CGFloat(363 + level * 149)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 211, y: y))
            path.line(to: NSPoint(x: 512, y: y - 146))
            path.line(to: NSPoint(x: 813, y: y))
            if level < 2 {
                path.line(to: NSPoint(x: 713, y: y + 49))
                path.line(to: NSPoint(x: 512, y: y - 49))
                path.line(to: NSPoint(x: 311, y: y + 49))
            } else {
                path.line(to: NSPoint(x: 512, y: y + 146))
            }
            path.close()
            let mint = NSColor(srgbRed: 0.64, green: 0.90, blue: 0.81, alpha: 1)
            (level == 1 ? mint : NSColor(white: 0.965, alpha: 1)).setFill()
            path.fill()
        }
        NSGraphicsContext.current = nil
        let suffix = scale == 2 ? "@2x" : ""
        let url = destination.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }
}
