import AppKit
import MusicCore
import SwiftUI

/// Geometry of the record row: where each record sits and how much the pointer magnifies it.
struct RailLayout {
    static let sleeve: CGFloat = 124
    static let spacing: CGFloat = 58
    static let maxScale: CGFloat = 0.6
    /// Extra room opened on each side of the pointer.
    static let spread: CGFloat = 118
    static let spreadSigma: CGFloat = 105
    static let focusSigma: CGFloat = 62
    static let sideMargin: CGFloat = 190

    let width: CGFloat
    let count: Int
    var offset: CGFloat
    var pointerX: CGFloat
    /// 0 = pointer far away, 1 = pointer on the records.
    var strength: CGFloat

    private var contentWidth: CGFloat { CGFloat(max(count - 1, 0)) * Self.spacing }
    var maxOffset: CGFloat { max(0, contentWidth - (width - Self.sideMargin * 2)) }
    private var origin: CGFloat { max(Self.sideMargin, (width - contentWidth) / 2) }

    private func baseX(_ i: Int) -> CGFloat { origin + CGFloat(i) * Self.spacing - offset }

    func x(_ i: Int) -> CGFloat {
        let d = baseX(i) - pointerX
        let push = Self.spread * (1 - exp(-abs(d) / Self.spreadSigma)) * strength
        return pointerX + d + (d < 0 ? -push : push)
    }

    /// 1 when the pointer is right on the record.
    func focus(_ i: Int) -> CGFloat {
        let d = (baseX(i) - pointerX) / Self.focusSigma
        return exp(-d * d) * strength
    }

    func distance(_ i: Int) -> CGFloat { abs(baseX(i) - pointerX) }

    /// The spread keeps order, so the nearest base position is also the record under the pointer.
    var hit: Int? {
        guard count > 0, strength > 0.9 else { return nil }
        let i = Int(((pointerX - origin + offset) / Self.spacing).rounded())
        guard (0..<count).contains(i), abs(x(i) - pointerX) < Self.sleeve * 0.8 else { return nil }
        return i
    }

    var visible: Range<Int> {
        guard count > 0 else { return 0..<0 }
        let pad = Self.sleeve + Self.spread
        let lo = Int(((-pad - origin + offset) / Self.spacing).rounded(.down))
        let hi = Int(((width + pad - origin + offset) / Self.spacing).rounded(.up))
        let start = min(max(lo, 0), count)
        return start..<max(start, min(hi + 1, count))
    }
}

struct RecordRail: View {
    @ObservedObject var model: LPModel
    let width: CGFloat
    let height: CGFloat
    /// Called with the record and its disc centre in the rail's coordinates.
    let onPick: (Track, CGPoint) -> Void

    @State private var offset: CGFloat = 0
    @State private var pointerX: CGFloat = 0
    @State private var strength: CGFloat = 0
    @State private var dealt = false
    @State private var pressed = false

    static let shelfInset: CGFloat = 54

    private var layout: RailLayout {
        RailLayout(width: width, count: model.tracks.count, offset: offset, pointerX: pointerX, strength: strength)
    }

    var body: some View {
        let layout = layout
        let hit = layout.hit
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.visible), id: \.self) { i in
                record(i, layout, isHit: i == hit)
            }
            if let hit, model.tracks.indices.contains(hit) { caption(model.tracks[hit], x: layout.x(hit)) }
            RailInput(
                onMove: { moved(to: $0) },
                onExit: { withAnimation(.spring(duration: 0.45)) { strength = 0 } },
                onScroll: { scrolled($0) },
                onPress: { pressed = $0 },
                onClick: { clicked(at: $0) }
            )
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .onChange(of: model.tracks) { deal() }
        .onAppear {
            pointerX = width / 2
            deal()
        }
    }

    private func record(_ i: Int, _ layout: RailLayout, isHit: Bool) -> some View {
        let track = model.tracks[i]
        let focus = layout.focus(i)
        let side = RailLayout.sleeve
        let onPlatter = track.id == model.current?.id
        let order = CGFloat(i - layout.visible.lowerBound)
        return ZStack(alignment: .topLeading) {
            DiscView(cover: nil, tint: CoverArt.tint(track), art: RecordArt(vinyl: model.art(for: track.id).vinyl, vinylFit: model.art(for: track.id).vinylFit))
                .frame(width: side * 0.94, height: side * 0.94)
                .offset(x: side * 0.03, y: -side * 0.24 * focus)
                .opacity(onPlatter ? 0 : 1)
            CoverArt(track: track, cover: model.covers[track.id])
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                .overlay(alignment: .leading) {
                    LinearGradient(colors: [.white.opacity(0.28), .black.opacity(0.12), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 7)
                }
                .shadow(color: .black.opacity(0.45), radius: 7, x: -4, y: 4)
        }
        .frame(width: side, height: side)
        .rotation3DEffect(.degrees(Double(46 * (1 - focus))), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .scaleEffect(1 + RailLayout.maxScale * focus - (isHit && pressed ? 0.06 : 0), anchor: .bottom)
        .animation(.spring(duration: 0.2), value: pressed)
        .opacity(dealt ? 1 : 0)
        .offset(y: dealt ? -8 * focus : 70)
        .animation(.spring(duration: 0.6, bounce: 0.25).delay(Double(min(order, 30)) * 0.018), value: dealt)
        .position(x: layout.x(i), y: height - Self.shelfInset - side / 2)
        .zIndex(-Double(layout.distance(i)))
    }

    private func caption(_ track: Track, x: CGFloat) -> some View {
        VStack(spacing: 2) {
            Text(track.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
        }
        .lineLimit(1)
        .frame(width: 320)
        .position(x: min(max(x, 170), width - 170), y: height - 25)
        .zIndex(10)
        .allowsHitTesting(false)
    }

    /// Slides the new playlist's records up onto the shelf.
    private func deal() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            dealt = false
            let i = model.tracks.firstIndex { $0.id == model.current?.id } ?? 0
            offset = min(max(0, CGFloat(i) * RailLayout.spacing + RailLayout.sideMargin - width / 2), layout.maxOffset)
        }
        guard !model.tracks.isEmpty else { return }
        DispatchQueue.main.async { dealt = true }
    }

    private func moved(to p: CGPoint) {
        let top = height - Self.shelfInset - RailLayout.sleeve
        // Records start growing while the pointer is still above them.
        let target = min(max(1 - (top - 60 - p.y) / 90, 0), 1)
        if strength < 0.05 { pointerX = p.x }
        withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.86)) {
            pointerX = p.x
            strength = target
        }
    }

    private func scrolled(_ delta: CGFloat) {
        offset = min(max(offset - delta, 0), layout.maxOffset)
    }

    private func clicked(at p: CGPoint) {
        guard let i = layout.hit, model.tracks.indices.contains(i) else { return }
        let side = RailLayout.sleeve
        let grown = side * (1 + RailLayout.maxScale)
        onPick(model.tracks[i], CGPoint(x: layout.x(i), y: height - Self.shelfInset - grown - side * 0.2))
    }
}

/// Pointer input through AppKit: the scene must react although its app is never the active one.
struct RailInput: NSViewRepresentable {
    let onMove: (CGPoint) -> Void
    let onExit: () -> Void
    let onScroll: (CGFloat) -> Void
    let onPress: (Bool) -> Void
    let onClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> InputView { InputView() }
    func updateNSView(_ view: InputView, context: Context) { view.input = self }

    final class InputView: NSView {
        var input: RailInput?
        private var down: CGPoint?
        private var dragged = false

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
            ))
        }

        private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
        override func mouseEntered(with event: NSEvent) { input?.onMove(point(event)) }
        override func mouseMoved(with event: NSEvent) { input?.onMove(point(event)) }
        override func mouseExited(with event: NSEvent) { input?.onExit() }

        override func scrollWheel(with event: NSEvent) {
            let x = event.scrollingDeltaX, y = event.scrollingDeltaY
            input?.onScroll((abs(x) > abs(y) ? x : y) * (event.hasPreciseScrollingDeltas ? 1 : 20))
        }

        override func mouseDown(with event: NSEvent) {
            down = point(event)
            dragged = false
            input?.onPress(true)
        }

        override func mouseDragged(with event: NSEvent) {
            let p = point(event)
            if let down, abs(p.x - down.x) > 5 { dragged = true }
            if dragged {
                input?.onScroll(event.deltaX)
                input?.onMove(p)
            }
        }

        override func mouseUp(with event: NSEvent) {
            input?.onPress(false)
            if !dragged { input?.onClick(point(event)) }
            down = nil
        }
    }
}

/// Sleeve art; a plain printed sleeve when the song has none.
struct CoverArt: View {
    let track: Track
    let cover: NSImage?

    var body: some View {
        if let cover {
            Image(nsImage: cover).resizable().scaledToFill()
        } else {
            ZStack(alignment: .bottomLeading) {
                Self.tint(track)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.system(size: 13, weight: .bold)).lineLimit(3)
                    Text(track.artist).font(.system(size: 9.5)).opacity(0.75).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(10)
            }
        }
    }

    /// Stable color per artist.
    static func tint(_ track: Track) -> Color {
        let hash = track.artist.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.42, brightness: 0.45)
    }
}
