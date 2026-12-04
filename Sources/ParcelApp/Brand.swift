import ParcelCore
import SwiftUI

enum Brand {
    static let purple = Color(red: 0x85 / 255, green: 0x59 / 255, blue: 0xA5 / 255)
    static let teal = Color(red: 0x59 / 255, green: 0xA5 / 255, blue: 0x9A / 255)

    static var gradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: purple, location: 0.10),
                .init(color: teal, location: 0.90)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

/// A wrapped box. The ribbon and the insides of the bow are holes, so whatever is behind shows through.
struct ParcelMark: View {
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            context.fill(ParcelArtworkPath.mark(side: side, origin: origin), with: .foreground, style: FillStyle(eoFill: true))
        }
    }
}

enum ParcelArtworkPath {
    static func mark(side: CGFloat, origin: CGPoint = .zero) -> Path {
        var path = Path()
        let box = CGRect(x: origin.x + side * 0.14, y: origin.y + side * 0.28, width: side * 0.72, height: side * 0.58)
        path.addRoundedRect(in: box, cornerSize: CGSize(width: box.width * 0.14, height: box.width * 0.14))

        let ribbon = side * 0.07
        let inset = side * 0.10
        let vertical = CGRect(
            x: box.midX - ribbon / 2,
            y: box.minY + inset,
            width: ribbon,
            height: box.height - inset * 2
        )
        let horizontal = CGRect(
            x: box.minX + inset,
            y: box.minY + box.height * 0.36 - ribbon / 2,
            width: box.width - inset * 2,
            height: ribbon
        )
        path.addPath(plusHole(vertical: vertical, horizontal: horizontal))

        let bow = CGSize(width: side * 0.28, height: side * 0.16)
        let gap = side * 0.045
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

    private static func plusHole(vertical: CGRect, horizontal: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: horizontal.minX, y: horizontal.minY))
        path.addLine(to: CGPoint(x: vertical.minX, y: horizontal.minY))
        path.addLine(to: CGPoint(x: vertical.minX, y: vertical.minY))
        path.addLine(to: CGPoint(x: vertical.maxX, y: vertical.minY))
        path.addLine(to: CGPoint(x: vertical.maxX, y: horizontal.minY))
        path.addLine(to: CGPoint(x: horizontal.maxX, y: horizontal.minY))
        path.addLine(to: CGPoint(x: horizontal.maxX, y: horizontal.maxY))
        path.addLine(to: CGPoint(x: vertical.maxX, y: horizontal.maxY))
        path.addLine(to: CGPoint(x: vertical.maxX, y: vertical.maxY))
        path.addLine(to: CGPoint(x: vertical.minX, y: vertical.maxY))
        path.addLine(to: CGPoint(x: vertical.minX, y: horizontal.maxY))
        path.addLine(to: CGPoint(x: horizontal.minX, y: horizontal.maxY))
        path.closeSubpath()
        return path
    }
}

#if os(macOS)
import AppKit

enum ParcelArtwork {
    @MainActor
    static let menuBarImage: NSImage = makeMenuBarImage()

    @MainActor
    private static func makeMenuBarImage() -> NSImage {
        // WakeBridge's bolt is a 16pt symbol. The parcel fills about three quarters of this canvas,
        // so 22pt puts the same amount of ink in the menu bar.
        let side: CGFloat = 22
        let renderer = ImageRenderer(
            content: ParcelMark()
                .frame(width: side, height: side)
                .foregroundStyle(.black)
        )
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: side, height: side))
        image.isTemplate = true
        image.size = NSSize(width: side, height: side)
        return image
    }
}
#endif

#if os(macOS)
struct RemoveAutomaticTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}
#endif

struct ParcelGlyph: View {
    var icon: String
    var size: CGFloat = 16

    var body: some View {
        let resolved = ComputerIcon.resolve(icon)
        Group {
            if resolved == .linux {
                LinuxMark()
            } else if resolved == .windows {
                WindowsMark()
            } else {
                Image(systemName: resolved.rawValue)
                    .font(.system(size: size))
            }
        }
        .frame(width: size + 8, height: size + 8)
        .accessibilityHidden(true)
    }
}

struct ParcelIconPicker: View {
    var selected: String
    var onPick: (ComputerIcon) -> Void

    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(ComputerIcon.Group.allCases, id: \.self) { group in
                    Text(group.rawValue)
                        .font(.headline)
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(ComputerIcon.allCases.filter { $0.group == group }) { icon in
                            Button {
                                onPick(icon)
                            } label: {
                                VStack(spacing: 4) {
                                    ParcelGlyph(icon: icon.rawValue, size: 18)
                                        .frame(height: 26)
                                    Text(icon.title)
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(icon == ComputerIcon.resolve(selected)
                                              ? Color.accentColor.opacity(0.18)
                                              : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                            .help(icon.title)
                        }
                    }
                }
            }
            .padding(16)
        }
        #if os(iOS)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #else
        .frame(width: 440, height: 420)
        #endif
    }
}

struct IconTile: View {
    var icon: String
    var size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.38, style: .continuous)
                .fill(Brand.gradient.opacity(0.18))
            ParcelGlyph(icon: icon, size: size)
                .foregroundStyle(Brand.gradient)
        }
    }
}

private struct WindowsMark: View {
    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 1) { pane; pane }
            HStack(spacing: 1) { pane; pane }
        }
        .padding(1)
    }

    private var pane: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
    }
}

private struct LinuxMark: View {
    var body: some View {
        Canvas { context, size in
            var body = Path()
            body.addEllipse(in: CGRect(x: size.width * 0.18, y: size.height * 0.34, width: size.width * 0.64, height: size.height * 0.6))
            var head = Path()
            head.addEllipse(in: CGRect(x: size.width * 0.26, y: size.height * 0.04, width: size.width * 0.48, height: size.height * 0.48))
            var beak = Path()
            beak.addEllipse(in: CGRect(x: size.width * 0.64, y: size.height * 0.2, width: size.width * 0.24, height: size.height * 0.14))
            context.fill(body, with: .foreground)
            context.fill(head, with: .foreground)
            context.fill(beak, with: .foreground)
        }
    }
}
