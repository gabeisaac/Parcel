import AppKit

func drawIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let canvas = CGFloat(size)
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)
    draw(in: ctx, size: canvas)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func draw(in ctx: CGContext, size: CGFloat) {
    let colors = [
        CGColor(srgbRed: 0x85 / 255, green: 0x59 / 255, blue: 0xA5 / 255, alpha: 1),
        CGColor(srgbRed: 0x59 / 255, green: 0xA5 / 255, blue: 0x9A / 255, alpha: 1)
    ] as CFArray
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: colors,
        locations: [0.10, 0.90]
    )!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: size / 2),
        end: CGPoint(x: size, y: size / 2),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(parcelBody(in: size))
    ctx.fillPath(using: .winding)
    ctx.setBlendMode(.destinationOut)
    ctx.addPath(parcelRibbon(in: size))
    ctx.fillPath(using: .winding)
    ctx.endTransparencyLayer()
}

func parcelBox(in size: CGFloat) -> CGRect {
    CGRect(x: size * 0.15, y: size * 0.34, width: size * 0.70, height: size * 0.50)
}

func bowLoops(in size: CGFloat) -> [CGRect] {
    let box = parcelBox(in: size)
    let loop = CGSize(width: size * 0.24, height: size * 0.145)
    let y = box.minY - loop.height * 0.62
    return [
        CGRect(x: size * 0.50 - size * 0.018 - loop.width, y: y, width: loop.width, height: loop.height),
        CGRect(x: size * 0.50 + size * 0.018, y: y, width: loop.width, height: loop.height)
    ]
}

/// A parcel: rounded box, a flat bow, and a knot where the ribbon is tied.
func parcelBody(in size: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let box = parcelBox(in: size)
    let corner = box.width * 0.16
    path.addPath(CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil))
    for loop in bowLoops(in: size) {
        path.addEllipse(in: loop)
    }
    let knot = size * 0.078
    path.addEllipse(in: CGRect(x: size * 0.50 - knot / 2, y: box.minY - knot * 0.42, width: knot, height: knot))
    return path
}

/// The insides of the bow and a ribbon that runs down the box and across it.
func parcelRibbon(in size: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let box = parcelBox(in: size)
    for loop in bowLoops(in: size) {
        path.addEllipse(in: loop.insetBy(dx: loop.width * 0.24, dy: loop.height * 0.26))
    }
    let center = CGPoint(x: box.midX, y: box.minY + box.height * 0.46)
    path.addPath(crossedRibbon(
        center: center,
        thickness: size * 0.052,
        vertical: box.height * 0.34,
        horizontal: box.width * 0.30
    ))
    return path
}

/// One plus-shaped outline with round ends, so the crossing stays open.
func crossedRibbon(center: CGPoint, thickness: CGFloat, vertical: CGFloat, horizontal: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let radius = thickness / 2
    let verticalArm = vertical - radius
    let arm = horizontal - radius
    path.move(to: CGPoint(x: center.x - radius, y: center.y - verticalArm))
    path.addArc(center: CGPoint(x: center.x, y: center.y - verticalArm), radius: radius, startAngle: .pi, endAngle: 0, clockwise: false)
    path.addLine(to: CGPoint(x: center.x + radius, y: center.y - radius))
    path.addLine(to: CGPoint(x: center.x + arm, y: center.y - radius))
    path.addArc(center: CGPoint(x: center.x + arm, y: center.y), radius: radius, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    path.addLine(to: CGPoint(x: center.x + radius, y: center.y + radius))
    path.addLine(to: CGPoint(x: center.x + radius, y: center.y + verticalArm))
    path.addArc(center: CGPoint(x: center.x, y: center.y + verticalArm), radius: radius, startAngle: 0, endAngle: .pi, clockwise: false)
    path.addLine(to: CGPoint(x: center.x - radius, y: center.y + radius))
    path.addLine(to: CGPoint(x: center.x - arm, y: center.y + radius))
    path.addArc(center: CGPoint(x: center.x - arm, y: center.y), radius: radius, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false)
    path.addLine(to: CGPoint(x: center.x - radius, y: center.y - radius))
    path.closeSubpath()
    return path
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sizes = [16, 32, 64, 128, 256, 512, 1024]
for size in sizes {
    let rep = drawIcon(size: size)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: root.appendingPathComponent("icon_\(size).png"))
}
print("wrote \(sizes.count) icons")
