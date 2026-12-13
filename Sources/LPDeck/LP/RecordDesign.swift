import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MusicCore

/// How a picture sits in its part: zoom, and a shift as a fraction of the part's width.
struct ArtFit: Codable, Equatable {
    var scale: CGFloat = 1
    var x: CGFloat = 0
    var y: CGFloat = 0

    static let identity = ArtFit()
    static let scales: ClosedRange<CGFloat> = 1...4
}

/// A user's own pictures for one record: the centre label and the vinyl around it.
struct RecordArt: Equatable {
    var label: NSImage?
    var vinyl: NSImage?
    var labelFit = ArtFit.identity
    var vinylFit = ArtFit.identity

    static let none = RecordArt()

    subscript(part: RecordPart) -> NSImage? {
        get { part == .label ? label : vinyl }
        set { if part == .label { label = newValue } else { vinyl = newValue } }
    }

    subscript(fit part: RecordPart) -> ArtFit {
        get { part == .label ? labelFit : vinylFit }
        set { if part == .label { labelFit = newValue } else { vinylFit = newValue } }
    }

    /// Changes whenever a picture or its fit changes, so the spinning disc knows to redraw.
    var id: String {
        let images = [label, vinyl].map { $0.map { "\(ObjectIdentifier($0))" } ?? "-" }
        let fits = [labelFit, vinylFit].map { "\($0.scale),\($0.x),\($0.y)" }
        return (images + fits).joined(separator: ":")
    }
}

enum RecordPart: String, CaseIterable, Codable {
    case label, vinyl

    var title: String { self == .label ? "Label" : "Vinyl" }
}

/// Pictures are kept as JPEG files in Application Support, one pair per track, with their fits in JSON.
enum RecordArtStore {
    private struct Fits: Codable {
        var label: ArtFit
        var vinyl: ArtFit
    }

    private static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LPDeck/records", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Track ids are hex, but keep the name safe anyway.
    private static func safe(_ id: String) -> String { id.filter { $0.isLetter || $0.isNumber } }

    private static func file(_ id: String, _ part: RecordPart) -> URL {
        folder.appendingPathComponent("\(safe(id))-\(part.rawValue).jpg")
    }

    private static func fitsFile(_ id: String) -> URL {
        folder.appendingPathComponent("\(safe(id))-fit.json")
    }

    static func load(_ id: String) -> RecordArt {
        let fits = (try? Data(contentsOf: fitsFile(id))).flatMap { try? JSONDecoder().decode(Fits.self, from: $0) }
        return RecordArt(label: NSImage(contentsOf: file(id, .label)), vinyl: NSImage(contentsOf: file(id, .vinyl)),
                         labelFit: fits?.label ?? .identity, vinylFit: fits?.vinyl ?? .identity)
    }

    static func saveFits(_ art: RecordArt, id: String) {
        if art.labelFit == .identity, art.vinylFit == .identity {
            try? FileManager.default.removeItem(at: fitsFile(id))
        } else if let data = try? JSONEncoder().encode(Fits(label: art.labelFit, vinyl: art.vinylFit)) {
            try? data.write(to: fitsFile(id), options: .atomic)
        }
    }

    /// Saves a square, centre-cropped copy no larger than 1024 px and returns it.
    static func save(_ image: NSImage, id: String, part: RecordPart) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = min(cg.width, cg.height)
        guard let square = cg.cropping(to: CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)) else { return nil }
        let out = min(side, 1024)
        guard let context = CGContext(data: nil, width: out, height: out, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(square, in: CGRect(x: 0, y: 0, width: out, height: out))
        guard let scaled = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.9]),
              (try? data.write(to: file(id, part), options: .atomic)) != nil else { return nil }
        return NSImage(cgImage: scaled, size: NSSize(width: out, height: out))
    }

    static func remove(_ id: String, part: RecordPart) {
        try? FileManager.default.removeItem(at: file(id, part))
    }
}

/// Window for the record on the platter. Hover the label or the vinyl for its buttons:
/// pick a picture, or move and zoom the one that is there.
struct RecordEditor: View {
    @ObservedObject var model: LPModel
    let track: Track
    let close: () -> Void

    @State var hover: RecordPart?
    /// Part whose picture is being moved and zoomed.
    @State var editing: RecordPart?
    @State private var dragStart: ArtFit?
    @State private var failed = false

    private let side: CGFloat = 340
    /// The label is the middle 36 % of the record (see `DiscView`).
    private var labelSide: CGFloat { side * 0.36 }

    var body: some View {
        let art = model.art(for: track.id)
        VStack(spacing: 18) {
            VStack(spacing: 3) {
                Text(track.title).font(.headline).lineLimit(1)
                Text(editing.map { "Drag to move the \($0.title.lowercased()) picture. Use the slider to resize it." }
                     ?? "Point at the center label or the vinyl to change its picture")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ZStack {
                DiscView(cover: model.covers[track.id] ?? (track.id == model.current?.id ? model.currentCover : nil),
                         tint: CoverArt.tint(track), art: art)
                DiscSheen()
                highlight(editing ?? hover)
                if editing == nil, let hover { buttons(for: hover, has: art[hover] != nil) }
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .onContinuousHover { phase in
                guard editing == nil else { return }
                if case .active(let p) = phase { hover = part(at: p) } else { hover = nil }
            }
            .gesture(editing == nil ? nil : moveGesture(art))
            .onTapGesture { p in
                if editing == nil, let part = part(at: p), art[part] == nil { choose(part) }
            }

            if failed {
                Text("That picture couldn't be used. Try another one.").font(.callout).foregroundStyle(.red)
            }
            if let editing {
                fitControls(editing, art)
            } else {
                HStack {
                    Button("Reset Label") { model.setArt(nil, part: .label, for: track.id) }.disabled(art.label == nil)
                    Button("Reset Vinyl") { model.setArt(nil, part: .vinyl, for: track.id) }.disabled(art.vinyl == nil)
                    Spacer()
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: side + 48)
    }

    /// Tints exactly the part under the pointer: the label disc, or the ring from the label to the rim.
    @ViewBuilder
    private func highlight(_ part: RecordPart?) -> some View {
        switch part {
        case .label:
            Circle().strokeBorder(Color.accentColor, lineWidth: 2.5)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
                .frame(width: labelSide, height: labelSide)
                .allowsHitTesting(false)
        case .vinyl:
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.18))
                    .mask(Circle().strokeBorder(.white, lineWidth: (side - labelSide) / 2))
                Circle().strokeBorder(Color.accentColor, lineWidth: 2.5)
                Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).frame(width: labelSide, height: labelSide)
            }
            .allowsHitTesting(false)
        case nil:
            EmptyView()
        }
    }

    /// Small floating buttons over the hovered part.
    private func buttons(for part: RecordPart, has picture: Bool) -> some View {
        VStack(spacing: 5) {
            pill(picture ? "Change Picture…" : "Choose Picture…") { choose(part) }
            if picture {
                pill("Size & Position") { editing = part }
            }
        }
        // Vinyl buttons sit low on the ring, clear of the label.
        .offset(y: part == .label ? 0 : side * 0.34)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.black.opacity(0.75), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .foregroundStyle(.white)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func fitControls(_ part: RecordPart, _ art: RecordArt) -> some View {
        let fit = art[fit: part]
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text("Size").font(.callout)
                Image(systemName: "photo").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(value: Binding(
                    get: { fit.scale },
                    set: { model.setFit(ArtFit(scale: $0, x: fit.x, y: fit.y), part: part, for: track.id, save: false) }
                ), in: ArtFit.scales) { editing in
                    if !editing { model.setFit(model.art(for: track.id)[fit: part], part: part, for: track.id, save: true) }
                }
                Image(systemName: "photo").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            HStack {
                Button("Reset Size & Position") { model.setFit(.identity, part: part, for: track.id, save: true) }
                    .disabled(fit == .identity)
                Spacer()
                Button("Done") {
                    model.setFit(model.art(for: track.id)[fit: part], part: part, for: track.id, save: true)
                    editing = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    /// Dragging anywhere on the record moves the picture being edited.
    private func moveGesture(_ art: RecordArt) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { g in
                guard let part = editing else { return }
                let start = dragStart ?? art[fit: part]
                if dragStart == nil { dragStart = start }
                let width = part == .label ? labelSide : side
                var fit = start
                fit.x = start.x + g.translation.width / width
                fit.y = start.y + g.translation.height / width
                model.setFit(fit, part: part, for: track.id, save: false)
            }
            .onEnded { _ in
                guard let part = editing else { return }
                dragStart = nil
                model.setFit(model.art(for: track.id)[fit: part], part: part, for: track.id, save: true)
            }
    }

    /// Which part a point on the record falls in.
    private func part(at p: CGPoint) -> RecordPart? {
        let r = hypot(p.x - side / 2, p.y - side / 2)
        if r <= labelSide / 2 { return .label }
        return r <= side / 2 ? .vinyl : nil
    }

    private func choose(_ part: RecordPart) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture for the \(part.title.lowercased())"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        failed = !(NSImage(contentsOf: url).map { model.setArt($0, part: part, for: track.id) } ?? false)
    }
}
