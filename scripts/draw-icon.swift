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
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(parcelMark(in: size))
    ctx.fillPath(using: .evenOdd)
}

/// A wrapped box. The ribbon and the insides of the bow are holes, so the gradient shows through.
func parcelMark(in size: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let box = CGRect(x: size * 0.14, y: size * 0.28, width: size * 0.72, height: size * 0.58)
    path.addPath(CGPath(roundedRect: box, cornerWidth: box.width * 0.14, cornerHeight: box.width * 0.14, transform: nil))

    let ribbon = size * 0.07
    let inset = size * 0.10
    let vertical = CGRect(
        x: box.midX - ribbon / 2,
        y: box.minY + inset,
        width: ribbon,
        height: box.height - inset * 2
    )
    let bandTop = box.minY + box.height * 0.36 - ribbon / 2
    let horizontal = CGRect(
        x: box.minX + inset,
        y: bandTop,
        width: box.width - inset * 2,
        height: ribbon
    )
    path.addPath(plusHole(vertical: vertical, horizontal: horizontal))

    let bow = CGSize(width: size * 0.28, height: size * 0.16)
    let gap = size * 0.045
    let loops = [
        CGRect(x: box.midX - gap / 2 - bow.width, y: box.minY - bow.height, width: bow.width, height: bow.height),
        CGRect(x: box.midX + gap / 2, y: box.minY - bow.height, width: bow.width, height: bow.height)
    ]
    for loop in loops {
        path.addEllipse(in: loop)
        path.addEllipse(in: loop.insetBy(dx: bow.width * 0.23, dy: bow.height * 0.24))
    }
    let knot = gap * 0.95
    path.addEllipse(in: CGRect(x: box.midX - knot / 2, y: box.minY - bow.height * 0.62, width: knot, height: knot))
    return path
}

func plusHole(vertical: CGRect, horizontal: CGRect) -> CGPath {
    let path = CGMutablePath()
    let left = horizontal.minX
    let right = horizontal.maxX
    let top = vertical.minY
    let bottom = vertical.maxY
    let innerLeft = vertical.minX
    let innerRight = vertical.maxX
    let innerTop = horizontal.minY
    let innerBottom = horizontal.maxY
    path.move(to: CGPoint(x: left, y: innerTop))
    path.addLine(to: CGPoint(x: innerLeft, y: innerTop))
    path.addLine(to: CGPoint(x: innerLeft, y: top))
    path.addLine(to: CGPoint(x: innerRight, y: top))
    path.addLine(to: CGPoint(x: innerRight, y: innerTop))
    path.addLine(to: CGPoint(x: right, y: innerTop))
    path.addLine(to: CGPoint(x: right, y: innerBottom))
    path.addLine(to: CGPoint(x: innerRight, y: innerBottom))
    path.addLine(to: CGPoint(x: innerRight, y: bottom))
    path.addLine(to: CGPoint(x: innerLeft, y: bottom))
    path.addLine(to: CGPoint(x: innerLeft, y: innerBottom))
    path.addLine(to: CGPoint(x: left, y: innerBottom))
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
