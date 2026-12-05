import ParcelCore
import SwiftUI
import UniformTypeIdentifiers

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

/// A parcel: box, bow, and ribbon. The bow holes and the ribbon are cut out.
struct ParcelMark: View {
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            context.fill(ParcelArtworkPath.body(side: side, origin: origin), with: .foreground)
            context.blendMode = .destinationOut
            context.fill(ParcelArtworkPath.ribbon(side: side, origin: origin), with: .foreground)
        }
    }
}

enum ParcelArtworkPath {
    static func body(side: CGFloat, origin: CGPoint = .zero) -> Path {
        var path = Path()
        let box = boxRect(side: side, origin: origin)
        let corner = box.width * 0.16
        path.addRoundedRect(in: box, cornerSize: CGSize(width: corner, height: corner))
        for loop in bowLoops(side: side, origin: origin) {
            path.addEllipse(in: loop)
        }
        let knot = side * 0.078
        path.addEllipse(in: CGRect(x: origin.x + side * 0.50 - knot / 2, y: box.minY - knot * 0.42, width: knot, height: knot))
        return path
    }

    static func ribbon(side: CGFloat, origin: CGPoint = .zero) -> Path {
        var path = Path()
        for loop in bowLoops(side: side, origin: origin) {
            path.addEllipse(in: loop.insetBy(dx: loop.width * 0.24, dy: loop.height * 0.26))
        }
        let box = boxRect(side: side, origin: origin)
        path.addPath(crossedRibbon(
            center: CGPoint(x: box.midX, y: box.minY + box.height * 0.46),
            thickness: side * 0.052,
            vertical: box.height * 0.34,
            horizontal: box.width * 0.30
        ))
        return path
    }

    private static func boxRect(side: CGFloat, origin: CGPoint) -> CGRect {
        CGRect(x: origin.x + side * 0.15, y: origin.y + side * 0.34, width: side * 0.70, height: side * 0.50)
    }

    private static func bowLoops(side: CGFloat, origin: CGPoint) -> [CGRect] {
        let box = boxRect(side: side, origin: origin)
        let loop = CGSize(width: side * 0.24, height: side * 0.145)
        let y = box.minY - loop.height * 0.62
        return [
            CGRect(x: origin.x + side * 0.50 - side * 0.018 - loop.width, y: y, width: loop.width, height: loop.height),
            CGRect(x: origin.x + side * 0.50 + side * 0.018, y: y, width: loop.width, height: loop.height)
        ]
    }

    private static func crossedRibbon(center: CGPoint, thickness: CGFloat, vertical: CGFloat, horizontal: CGFloat) -> Path {
        var path = Path()
        let radius = thickness / 2
        let verticalArm = vertical - radius
        let arm = horizontal - radius
        path.move(to: CGPoint(x: center.x - radius, y: center.y - verticalArm))
        path.addArc(center: CGPoint(x: center.x, y: center.y - verticalArm), radius: radius, startAngle: .radians(.pi), endAngle: .radians(0), clockwise: false)
        path.addLine(to: CGPoint(x: center.x + radius, y: center.y - radius))
        path.addLine(to: CGPoint(x: center.x + arm, y: center.y - radius))
        path.addArc(center: CGPoint(x: center.x + arm, y: center.y), radius: radius, startAngle: .radians(-.pi / 2), endAngle: .radians(.pi / 2), clockwise: false)
        path.addLine(to: CGPoint(x: center.x + radius, y: center.y + radius))
        path.addLine(to: CGPoint(x: center.x + radius, y: center.y + verticalArm))
        path.addArc(center: CGPoint(x: center.x, y: center.y + verticalArm), radius: radius, startAngle: .radians(0), endAngle: .radians(.pi), clockwise: false)
        path.addLine(to: CGPoint(x: center.x - radius, y: center.y + radius))
        path.addLine(to: CGPoint(x: center.x - arm, y: center.y + radius))
        path.addArc(center: CGPoint(x: center.x - arm, y: center.y), radius: radius, startAngle: .radians(.pi / 2), endAngle: .radians(-.pi / 2), clockwise: false)
        path.addLine(to: CGPoint(x: center.x - radius, y: center.y - radius))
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

struct FileSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search", text: $text)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { focused = false }
                    .autocorrectionDisabled()
#if os(iOS)
                    .textInputAutocapitalization(.never)
#endif
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: Capsule())
#if os(iOS)
            if focused {
                Button("Done") { focused = false }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
            }
#endif
        }
    }
}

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

struct FileTypeIcon: View {
    var name: String
    var isDirectory: Bool

    var body: some View {
        Group {
            switch FileSymbol.mark(isDirectory: isDirectory, name: name) {
            case .symbol(let symbol):
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
            case .letters(let letters):
                Text(letters)
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(-0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(isDirectory ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.gradient))
        .frame(width: 26, height: 18)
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

struct ReorderGrip: View {
    var id: UUID
    @Binding var draggingID: UUID?

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .accessibilityLabel("Drag to reorder")
            #if os(macOS)
            .help("Drag to reorder")
            #endif
            .onDrag {
                draggingID = id
                return NSItemProvider(object: id.uuidString as NSString)
            }
    }
}

struct HelpLabel: View {
    var title: String
    var help: String

    init(_ title: String, help: String) {
        self.title = title
        self.help = help
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title)
            HelpMark(text: help)
        }
    }
}

/// A small question mark that sits above the line and explains the control.
struct HelpMark: View {
    var text: String
    @State private var shown = false
    #if os(macOS)
    @State private var hoverToken = 0
    #endif

    var body: some View {
        Button {
            shown = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: markSize))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .frame(width: markSize + 2, height: markSize + 2)
        .alignmentGuide(.firstTextBaseline) { dimensions in
            dimensions[.bottom] - 2
        }
        #if os(macOS)
        .onHover { inside in
            hoverToken += 1
            let token = hoverToken
            guard inside else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if token == hoverToken {
                    shown = true
                }
            }
        }
        #endif
        .popover(isPresented: $shown, arrowEdge: .top) {
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 260, alignment: .leading)
                .padding(12)
                .fixedSize(horizontal: false, vertical: true)
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
        }
        .accessibilityLabel("Help")
        .accessibilityHint(text)
    }

    private var markSize: CGFloat {
        #if os(macOS)
        11
        #else
        15
        #endif
    }
}

extension View {
    func computerDrop(id: UUID, draggingID: Binding<UUID?>, reorder: @escaping (UUID, UUID) -> Void) -> some View {
        onDrop(of: [.plainText], isTargeted: nil) { _ in
            guard let dragging = draggingID.wrappedValue, dragging != id else { return false }
            reorder(dragging, id)
            draggingID.wrappedValue = nil
            return true
        }
    }
}
