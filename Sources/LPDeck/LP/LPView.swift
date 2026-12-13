import AppKit
import MusicCore
import SwiftUI

/// Full-desktop scene: turntable above, the chosen playlist's records on a shelf below.
struct LPView: View {
    @ObservedObject var model: LPModel
    @ObservedObject var app: AppModel
    let insets: EdgeInsets
    var snapshot = false

    @State private var flight: Flight?
    @State private var flown = false
    @State private var discShown = true
    @State private var platterTrack: Track?

    private static let railHeight: CGFloat = 330
    private static let flightTime = 0.85
    private static let musicLead = 0.35

    /// A disc travelling from its sleeve to the platter.
    private struct Flight: Equatable {
        let id = UUID()
        let track: Track
        let from: CGPoint
        var image: CGImage? = nil
        static func == (a: Flight, b: Flight) -> Bool { a.id == b.id }
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let deck = deckSize(size)
            let infoWidth = deck.width * 0.62
            let lyricsWidth = min(400, size.width - deck.width - infoWidth - 70 - 64 - 80)
            let showLyrics = model.lyricsOn && lyricsWidth > 160
            let group = deck.width + 70 + infoWidth + (showLyrics ? 64 + lyricsWidth : 0)
            let center = CGPoint(
                x: showLyrics ? (size.width - group) / 2 + deck.width / 2 : size.width * 0.5 - deck.width * 0.36,
                y: deckY(size, deck)
            )
            ZStack(alignment: .topLeading) {
                background(size)
                ZStack {
                    if PlaylistTheme.snows(model.playlist) {
                        SnowView().frame(width: size.width, height: size.height).transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 1.5), value: PlaylistTheme.snows(model.playlist))
                .allowsHitTesting(false)
                Turntable(
                    model: model, app: app, size: deck, track: platterTrack,
                    discShown: discShown && flight == nil, armBusy: flight != nil, snapshot: snapshot
                )
                .environment(\.deckFinish, model.finish)
                .animation(.easeInOut(duration: 0.4), value: model.finish)
                .modifier(DeckTilt())
                .position(center)
                info
                    .frame(width: infoWidth, alignment: .leading)
                    .position(x: center.x + deck.width * 0.5 + 70 + infoWidth / 2, y: center.y)
                if showLyrics {
                    LyricsPanel(model: model)
                        .frame(width: lyricsWidth, height: deck.height + 30)
                        .position(x: center.x + deck.width * 0.5 + 70 + infoWidth + 64 + lyricsWidth / 2, y: center.y)
                        .transition(.opacity)
                }
                playlistBar
                    .opacity(model.shelfShown ? 1 : 0)
                    .offset(y: shelfDrop)
                    .frame(width: size.width)
                    .position(x: size.width / 2, y: size.height - insets.bottom - Self.railHeight - 6)
                RecordRail(model: model, width: size.width, height: Self.railHeight) { track, p in
                    pick(track, from: CGPoint(x: p.x, y: p.y + size.height - insets.bottom - Self.railHeight), side: deck.height * Turntable.discRatio)
                }
                .offset(y: size.height - insets.bottom - Self.railHeight + shelfDrop)
                .allowsHitTesting(model.shelfShown)
                if let flight {
                    // Flown inside a deck-sized frame tilted exactly like the deck, so on touchdown it sits
                    // on the very spot, size and slant of the platter's record and the swap is invisible.
                    let origin = CGPoint(x: center.x - deck.width / 2, y: center.y - deck.height / 2)
                    let side = deck.height * Turntable.discRatio
                    ZStack(alignment: .topLeading) {
                        Group {
                            if let image = flight.image {
                                Image(decorative: image, scale: 2).resizable()
                            } else {
                                DiscView(cover: model.covers[flight.track.id], tint: CoverArt.tint(flight.track),
                                         art: model.art(for: flight.track.id))
                            }
                        }
                        .frame(width: side, height: side)
                        .rotationEffect(.degrees(flown ? 0 : -200))
                        .overlay(DiscSheen().opacity(flown ? 1 : 0))
                        .overlay(Circle()
                            .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 9, height: 9).shadow(radius: 1, y: 1).opacity(flown ? 1 : 0))
                        .scaleEffect(flown ? 1 : RailLayout.sleeve * 1.6 / side)
                        .shadow(color: .black.opacity(flown ? 0 : 0.5), radius: flown ? 0 : 22, y: flown ? 0 : 18)
                        .modifier(ArcPosition(from: CGPoint(x: flight.from.x - origin.x, y: flight.from.y - origin.y),
                                              to: CGPoint(x: deck.width * Turntable.platterCenter.x, y: deck.height * Turntable.platterCenter.y),
                                              t: flown ? 1 : 0))
                    }
                    .frame(width: deck.width, height: deck.height)
                    .modifier(DeckTilt(amount: flown ? 1 : 0))
                    .position(center)
                    .allowsHitTesting(false)
                    .id(flight.id)
                }
            }
        }
        .onAppear { platterTrack = model.current }
        .onChange(of: model.current) { _, track in changed(to: track) }
        .task(id: "\(model.lyricsOn)\(model.playing?.trackID ?? "")") { if !snapshot { await model.loadLyrics() } }
        .environment(\.colorScheme, .dark)
    }

    /// How far the shelf and its records sink below the screen when hidden.
    private var shelfDrop: CGFloat { model.shelfShown ? 0 : Self.railHeight + insets.bottom + 80 }

    private func deckSize(_ size: CGSize) -> CGSize {
        let space = size.height - insets.top - insets.bottom - Self.railHeight - 80
        let h = max(220, min(space * 0.94, 470))
        return CGSize(width: h * 1.3, height: h)
    }

    private func deckY(_ size: CGSize, _ deck: CGSize) -> CGFloat {
        insets.top + (size.height - insets.top - insets.bottom - (model.shelfShown ? Self.railHeight + 30 : 0)) / 2
    }

    // MARK: Changing records

    private func pick(_ track: Track, from p: CGPoint, side: CGFloat) {
        guard flight == nil else { return }
        if track.id == model.current?.id {
            model.togglePlay()
            return
        }
        // Drawn once, before anything moves: the flying record and the platter share this picture,
        // so nothing has to be drawn while the record is in the air or as it lands.
        let image = SpinningDisc.image(cover: model.covers[track.id], tint: CoverArt.tint(track),
                                       art: model.art(for: track.id), key: track.id, side: side)
        let next = Flight(track: track, from: p, image: image)
        withAnimation(.easeIn(duration: 0.22)) { discShown = false }
        flown = false
        flight = next
        // Music takes a moment to answer, so the song is asked for a little before touchdown.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.flightTime - Self.musicLead) { model.play(track) }
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.45, 0.05, 0.2, 1, duration: Self.flightTime)) {
                flown = true
            } completion: {
                platterTrack = track
                discShown = true
                flight = nil
            }
        }
    }

    /// Records changed elsewhere (next button, Music itself): the old disc lifts off, the new one drops on.
    private func changed(to track: Track?) {
        guard flight == nil, track?.id != platterTrack?.id else { return }
        withAnimation(.easeIn(duration: 0.28)) {
            discShown = false
        } completion: {
            guard flight == nil else { return }
            platterTrack = model.current
            withAnimation(.spring(duration: 0.5, bounce: 0.2)) { discShown = true }
        }
    }

    // MARK: Parts

    private func background(_ size: CGSize) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.21, green: 0.17, blue: 0.14), Color(red: 0.09, green: 0.075, blue: 0.065)],
                startPoint: .top, endPoint: .bottom
            )
            if let backdrop = model.backdrop {
                Image(nsImage: backdrop).resizable().interpolation(.high).scaledToFill()
                    .frame(width: size.width, height: size.height).clipped()
                    .opacity(0.75)
                    .id(ObjectIdentifier(backdrop))
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.4), .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
            // Shelf the records stand on.
            VStack(spacing: 0) {
                Spacer()
                Rectangle().fill(.white.opacity(0.22)).frame(height: 1)
                LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                    .frame(height: insets.bottom + RecordRail.shelfInset)
            }
            .offset(y: shelfDrop)
        }
        .frame(width: size.width, height: size.height)
        .animation(.easeInOut(duration: 0.9), value: model.backdrop)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.current?.title ?? "Pick a record")
                .font(.system(size: 34, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
            Text(model.current?.artist ?? "Click an LP below to play")
                .font(.system(size: 18)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                .padding(.top, 8)
            HStack(spacing: 30) {
                control("backward.fill", "Previous (←)", 18) { model.step(-1) }
                control(app.nowPlaying?.state == .playing ? "pause.fill" : "play.fill", "Play/Pause (Space)", 28) { model.togglePlay() }
                control("forward.fill", "Next (→)", 18) { model.step(1) }
                control("quote.bubble" + (model.lyricsOn ? ".fill" : ""), model.lyricsOn ? "Hide Lyrics (L)" : "Show Lyrics (L)", 18) {
                    model.toggleLyrics()
                }
                .opacity(model.lyricsOn ? 1 : 0.6)
                control(model.soundsOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                        model.soundsOn ? "Turn Off Record Sounds" : "Turn On Record Sounds", 18) {
                    model.soundsOn.toggle()
                }
                .opacity(model.soundsOn ? 1 : 0.6)
            }
            .padding(.top, 30)
            ProgressBar(model: model, app: app).padding(.top, 24)
            Text(model.message ?? (model.loading ? "Dropping the needle…" : " "))
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                .padding(.top, 10)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func control(_ symbol: String, _ label: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private var playlistBar: some View {
        ViewThatFits(in: .horizontal) {
            playlistRow
            ScrollView(.horizontal, showsIndicators: false) { playlistRow.padding(.horizontal, 40) }
        }
        .frame(height: 40)
    }

    private var playlistRow: some View {
        HStack(spacing: 6) {
            ForEach(model.playlists, id: \.id) { item in
                let on = item.id == model.playlist?.id
                Button { model.choose(item) } label: {
                    Text(item.name)
                        .font(.system(size: 14, weight: on ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(on ? 1 : 0.62))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(on ? 0.18 : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Song length bar; drag or click to jump.
private struct ProgressBar: View {
    @ObservedObject var model: LPModel
    @ObservedObject var app: AppModel
    @State private var dragging = false

    var body: some View {
        let status = model.playing
        let duration = status?.duration ?? 0
        let position = model.scrub ?? status?.position ?? 0
        let fraction = duration > 0 ? min(max(position / duration, 0), 1) : 0
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(.white.opacity(0.95)).frame(width: geo.size.width * fraction)
                }
                .frame(height: dragging ? 9 : 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            guard duration > 0 else { return }
                            dragging = true
                            model.beginScrub(duration * min(max(g.location.x / geo.size.width, 0), 1))
                        }
                        .onEnded { _ in
                            dragging = false
                            if let target = model.scrub { model.seek(to: target) }
                        }
                )
                .animation(.spring(duration: 0.2), value: dragging)
            }
            .frame(height: 20)
            HStack {
                Text(duration > 0 ? Self.clock(position) : "-:--")
                Spacer()
                Text(duration > 0 ? Self.clock(duration) : "-:--")
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
        .accessibilityElement()
        .accessibilityLabel("Playback Position")
        .accessibilityValue(Self.clock(position))
    }

    private static func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
}

/// Leans the deck back a little, as if seen from in front of it rather than straight above.
private struct DeckTilt: ViewModifier, Animatable {
    static let degrees = 22.0
    var amount: Double = 1

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(Self.degrees * amount), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.35)
    }
}

/// Moves along an arc rather than a straight line.
private struct ArcPosition: ViewModifier, Animatable {
    let from: CGPoint
    let to: CGPoint
    var t: CGFloat

    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let peak = CGPoint(x: from.x + (to.x - from.x) * 0.35, y: min(from.y, to.y) - 90)
        let u = 1 - t
        content.position(
            x: u * u * from.x + 2 * u * t * peak.x + t * t * to.x,
            y: u * u * from.y + 2 * u * t * peak.y + t * t * to.y
        )
    }
}

/// Turntable colour.
enum DeckFinish: String, CaseIterable {
    case silver, black

    var title: String { rawValue.capitalized }

    /// Maps a grey from the silver design onto this finish.
    func tone(_ white: Double) -> Color {
        self == .black ? Color(white: 0.045 + white * 0.09) : Color(white: white)
    }

    /// Indicator lights: blue on silver, red on black.
    var accent: Color { self == .black ? Color(red: 1, green: 0.22, blue: 0.16) : Color(red: 0.45, green: 0.75, blue: 1) }

    /// Printing on buttons.
    var ink: Color { self == .black ? .white.opacity(0.55) : .black.opacity(0.55) }
}

private struct DeckFinishKey: EnvironmentKey { static let defaultValue = DeckFinish.silver }

extension EnvironmentValues {
    var deckFinish: DeckFinish {
        get { self[DeckFinishKey.self] }
        set { self[DeckFinishKey.self] = newValue }
    }
}

struct Turntable: View {
    /// Platter centre as a fraction of the deck size.
    static let platterCenter = CGPoint(x: 0.4, y: 0.48)
    /// Disc diameter relative to the deck height.
    static let discRatio: CGFloat = 0.8

    @ObservedObject var model: LPModel
    @ObservedObject var app: AppModel
    let size: CGSize
    let track: Track?
    let discShown: Bool
    let armBusy: Bool
    var snapshot = false

    /// Grooves run from 0.47 to 0.21 of the disc's diameter (see `DiscView`); the needle tip sits
    /// 0.955 of the arm's length below the pivot.
    private static let outerGroove: CGFloat = 0.47
    private static let innerGroove: CGFloat = 0.21
    private static let armLength: CGFloat = 0.6
    private static let tipReach: CGFloat = 0.955

    private var platter: CGPoint { CGPoint(x: size.width * Self.platterCenter.x, y: size.height * Self.platterCenter.y) }
    private var reach: CGFloat { plate * Self.armLength * Self.tipReach }

    /// Arm angle that puts the needle tip `radius` points from the record's centre.
    private func needleAngle(radius: CGFloat) -> Double {
        let dx = pivot.x - platter.x, dy = platter.y - pivot.y
        let d = hypot(dx, dy)
        let s = min(max((d * d + reach * reach - radius * radius) / (2 * reach * d), -1), 1)
        return (asin(s) - atan2(dy, dx)) * 180 / .pi
    }

    /// Needle angle at the last groove; below `liftAngle` the needle is off the record.
    private var endAngle: Double { needleAngle(radius: plate * Self.discRatio * Self.innerGroove) }
    private var liftAngle: Double { needleAngle(radius: plate * Self.discRatio * 0.5) - 1 }

    /// Song progress (0…1) to arm angle: the needle crosses the grooves evenly, not the angle.
    private func armAngle(progress: Double) -> Double {
        let f = CGFloat(min(max(progress, 0), 1))
        return needleAngle(radius: plate * Self.discRatio * (Self.outerGroove + (Self.innerGroove - Self.outerGroove) * f))
    }

    private func progress(armAngle a: Double) -> Double {
        let rad = a * .pi / 180
        let tip = CGPoint(x: pivot.x - reach * sin(rad), y: pivot.y + reach * cos(rad))
        let r = hypot(tip.x - platter.x, tip.y - platter.y) / (plate * Self.discRatio)
        return Double(min(max((Self.outerGroove - r) / (Self.outerGroove - Self.innerGroove), 0), 1))
    }

    @State private var dragAngle: Double?
    @State private var grabOffset = 0.0

    private var plate: CGFloat { size.height }
    private var pivot: CGPoint { CGPoint(x: size.width * 0.865, y: plate * 0.2) }

    var body: some View {
        let disc = size.height * Self.discRatio
        let platter = CGPoint(x: size.width * Self.platterCenter.x, y: size.height * Self.platterCenter.y)
        let playing = (app.nowPlaying?.state == .playing || model.loading) && !armBusy && discShown
        ZStack(alignment: .topLeading) {
            SilverDeck(disc: disc, platter: platter, playing: playing, shuffle: model.shuffle, repeatMode: model.repeatMode,
                       shelf: model.shelfShown,
                       toggle: { model.togglePlay() }, toggleShuffle: { model.shuffle.toggle() }, cycleRepeat: { model.cycleRepeat() },
                       toggleShelf: { withAnimation(.spring(duration: 0.6, bounce: 0.15)) { model.shelfShown.toggle() } })
                .frame(width: size.width, height: size.height)
            spinningDisc(disc, spinning: playing)
                .overlay(DiscSheen())
                .frame(width: disc, height: disc)
                .scaleEffect(discShown ? 1 : 1.12)
                .opacity(discShown && track != nil ? 1 : 0)
                .contentShape(Circle())
                .onTapGesture { model.togglePlay() }
                .position(platter)
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 9, height: 9).shadow(radius: 1, y: 1).position(platter)
            // Arm base: a wide silver ring around the pivot.
            Circle()
                .fill(AngularGradient(colors: [model.finish.tone(0.95), model.finish.tone(0.6), model.finish.tone(0.97), model.finish.tone(0.55), model.finish.tone(0.95)], center: .center))
                .overlay(Circle().inset(by: plate * 0.025).fill(model.finish.tone(0.35)))
                .overlay(Circle().inset(by: plate * 0.04).fill(RadialGradient(colors: [model.finish.tone(0.78), model.finish.tone(0.42)], center: .topLeading, startRadius: 4, endRadius: plate * 0.16)).overlay(Circle().inset(by: plate * 0.04).strokeBorder(.black.opacity(0.35), lineWidth: 1)))
                .frame(width: plate * 0.26, height: plate * 0.26)
                // Flattened first: under the tilt the gradient otherwise loses its circular mask.
                .drawingGroup()
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                .position(pivot)
            Tonearm(length: plate * Self.armLength)
                .scaleEffect(dragAngle == nil ? 1 : 1.03, anchor: .top)
                // Wider than it looks, so the thin arm is easy to grab.
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
                .rotationEffect(.degrees(dragAngle ?? armAngle), anchor: .top)
                .animation(dragAngle == nil ? .spring(duration: 0.8, bounce: 0.12) : nil, value: dragAngle ?? armAngle)
                .gesture(needleDrag)
                .position(x: pivot.x, y: pivot.y + plate * 0.3)
            Circle()
                .fill(RadialGradient(colors: model.finish == .black ? [Color(white: 0.4), Color(white: 0.08)] : [Color(white: 0.98), Color(white: 0.55)], center: .topLeading, startRadius: 2, endRadius: 40))
                .frame(width: plate * 0.07, height: plate * 0.07)
                .overlay(Circle().fill(Color(white: 0.3)).frame(width: 5, height: 5))
                .shadow(color: .black.opacity(0.5), radius: 4, y: 3)
                .position(pivot)
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "deck")
    }

    private var needleDrag: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("deck"))
            .onChanged { g in
                guard let status = model.playing, discShown, !armBusy else { return }
                if dragAngle == nil { grabOffset = armAngle - pointerAngle(g.startLocation) }
                let angle = min(max(pointerAngle(g.location) + grabOffset, 0), endAngle)
                dragAngle = angle
                if angle < liftAngle {
                    model.beginScrub(0)
                } else {
                    model.beginScrub(status.duration * progress(armAngle: angle))
                }
            }
            .onEnded { _ in
                guard let angle = dragAngle else { return }
                if angle < liftAngle {
                    model.liftNeedle()
                } else {
                    model.armParked = false
                    model.seek(to: model.scrub ?? 0, resume: true)
                }
                dragAngle = nil
            }
    }

    /// Arm angle that would point at `p`: 0 hangs straight down, positive swings over the record.
    private func pointerAngle(_ p: CGPoint) -> Double {
        atan2(pivot.x - p.x, max(p.y - pivot.y, 1)) * 180 / .pi
    }

    @ViewBuilder
    private func spinningDisc(_ side: CGFloat, spinning: Bool) -> some View {
        let tint = track.map(CoverArt.tint) ?? .gray
        let art = track.map { model.art(for: $0.id) } ?? .none
        if snapshot && ProcessInfo.processInfo.environment["LP_REALDISC"] == nil {
            DiscView(cover: model.currentCover, tint: tint, art: art)
        } else {
            SpinningDisc(cover: track?.id == model.current?.id ? model.currentCover : track.flatMap { model.covers[$0.id] },
                         tint: tint, art: art, key: track?.id ?? "", side: side, spinning: spinning)
        }
    }

    /// Rest beside the platter; while a record is on, from the outer groove to the label.
    private var armAngle: Double {
        guard !armBusy, discShown else { return 0 }
        // Song on its way: the needle is already set down in the lead-in groove.
        if model.loading { return armAngle(progress: 0) }
        guard let s = model.playing, s.state != .stopped, !model.armParked else { return 0 }
        return armAngle(progress: (model.scrub ?? s.position) / s.duration)
    }
}

/// Brushed-silver deck seen from above, after a classic direct-drive turntable:
/// strobe-dotted platter with a gold ring, power knob and start/stop at the front left, long pitch fader at the right.
private struct SilverDeck: View {
    @Environment(\.deckFinish) private var finish
    let disc: CGFloat
    let platter: CGPoint
    let playing: Bool
    let shuffle: Bool
    let repeatMode: RepeatMode
    let shelf: Bool
    let toggle: () -> Void
    let toggleShuffle: () -> Void
    let cycleRepeat: () -> Void
    let toggleShelf: () -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                // Front edge, seen because the deck leans back.
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [finish.tone(0.55), finish.tone(0.3)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w, height: h + 16)
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 22)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [finish.tone(0.9), finish.tone(0.74), finish.tone(0.66)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        if finish == .silver { BrushedMetal().clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(
                        LinearGradient(colors: [.white.opacity(finish == .black ? 0.22 : 0.9), .black.opacity(0.2)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .frame(width: w, height: h)
                StrobeRim(disc: disc)
                    .frame(width: disc * 1.075, height: disc * 1.075)
                    .position(platter)
                // Top-left knob.
                Knob().frame(width: h * 0.075, height: h * 0.075).position(x: w * 0.065, y: h * 0.09)
                // Power knob with its light.
                Knob().frame(width: h * 0.065, height: h * 0.065).position(x: w * 0.065, y: h * 0.75)
                Circle().fill(finish.accent).frame(width: 4, height: 4).shadow(color: finish.accent, radius: 3)
                    .position(x: w * 0.1, y: h * 0.72)
                // Start/stop.
                Button(action: toggle) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(LinearGradient(colors: [finish.tone(0.92), finish.tone(0.7)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.black.opacity(0.35), lineWidth: 1))
                        .overlay(Text("START·STOP").font(.system(size: 6.5, weight: .medium)).foregroundStyle(finish.ink))
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                }
                .buttonStyle(.plain)
                .frame(width: w * 0.085, height: h * 0.1)
                .position(x: w * 0.07, y: h * 0.885)
                // 33 / 45.
                HStack(spacing: 4) {
                    ForEach(["33", "45"], id: \.self) { speed in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(LinearGradient(colors: [finish.tone(0.9), finish.tone(0.68)], startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.black.opacity(0.3), lineWidth: 0.8))
                            .overlay(alignment: .leading) {
                                Capsule().fill(speed == "33" && playing ? finish.accent : (finish == .black ? Color(white: 0.3) : Color(white: 0.5)))
                                    .frame(width: 5, height: 2).padding(.leading, 4)
                            }
                            .overlay(Text(speed).font(.system(size: 6, weight: .semibold)).foregroundStyle(finish.ink).offset(x: 3))
                            .frame(width: w * 0.045, height: h * 0.035)
                    }
                }
                .position(x: w * 0.19, y: h * 0.915)
                // Target light.
                ZStack {
                    Circle().fill(finish.tone(0.45)).frame(width: h * 0.04, height: h * 0.04)
                    Circle().fill(finish.tone(0.85)).frame(width: h * 0.022, height: h * 0.022)
                }
                .position(x: platter.x + disc * 0.43, y: h * 0.93)
                VStack(spacing: h * 0.04) {
                    ModeButton(symbol: "shuffle", label: shuffle ? "Shuffle: On" : "Shuffle: Off", on: shuffle, action: toggleShuffle)
                    ModeButton(symbol: repeatMode == .one ? "repeat.1" : "repeat",
                               label: "Repeat: \(repeatMode.rawValue.capitalized)", on: repeatMode != .off, action: cycleRepeat)
                    ModeButton(symbol: "music.note.list", label: shelf ? "Hide Playlists (P)" : "Show Playlists (P)", on: shelf, action: toggleShelf)
                }
                .frame(width: w * 0.075, height: h * 0.38)
                .position(x: w * 0.925, y: h * 0.71)
                // Arm rest.
                RoundedRectangle(cornerRadius: 2).fill(finish.tone(0.25)).frame(width: 7, height: h * 0.05)
                    .position(x: w * 0.9, y: h * 0.45)
            }
            // Pinned to the top: the front edge hangs 16 pt below, and centring would lift the platter rim off the record.
            .frame(width: w, height: h, alignment: .topLeading)
        }
    }
}

private struct Knob: View {
    @Environment(\.deckFinish) private var finish
    var body: some View {
        Circle()
            .fill(AngularGradient(colors: [finish.tone(0.95), finish.tone(0.6), finish.tone(0.97), finish.tone(0.55), finish.tone(0.95)], center: .center))
            .overlay(Circle().strokeBorder(.black.opacity(0.3), lineWidth: 1))
            .overlay(Circle().fill(finish.tone(0.5)).frame(width: 4, height: 4))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1.5)
    }
}

/// Small silver push button with a blue light that is lit while its mode is on.
private struct ModeButton: View {
    @Environment(\.deckFinish) private var finish
    let symbol: String
    let label: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(LinearGradient(colors: [finish.tone(0.93), finish.tone(0.7)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.black.opacity(0.3), lineWidth: 1))
                .overlay(Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(finish.ink))
                .overlay(alignment: .top) {
                    Capsule().fill(on ? finish.accent : (finish == .black ? Color(white: 0.3) : Color(white: 0.5)))
                        .frame(width: 10, height: 2.5)
                        .shadow(color: on ? finish.accent : .clear, radius: 3)
                        .padding(.top, 3)
                }
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Fine horizontal lines of brushed aluminium; fixed so the metal never shifts.
private struct BrushedMetal: View {
    @Environment(\.deckFinish) private var finish

    var body: some View {
        let shine = finish == .black ? 0.35 : 1.0
        return Canvas { context, size in
            var state: UInt64 = 0x2545_F491_4F6C_DD1D
            func random() -> CGFloat {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(state >> 33) / CGFloat(UInt32.max >> 1)
            }
            var y: CGFloat = 0
            while y < size.height {
                y += 1 + random() * 1.6
                let light = random() > 0.5
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.6)),
                             with: .color(light ? .white.opacity((0.1 + random() * 0.12) * shine) : .black.opacity(0.03 + random() * 0.05)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The platter: a silver edge with four rows of strobe dots, a gold ring, then the black rubber mat.
private struct StrobeRim: View {
    @Environment(\.deckFinish) private var finish
    let disc: CGFloat

    var body: some View {
        GeometryReader { geo in
            let d = geo.size.width
            let band = (d - disc) / 2
            ZStack {
                Circle().fill(AngularGradient(colors: [finish.tone(0.92), finish.tone(0.55), finish.tone(0.95), finish.tone(0.5), finish.tone(0.92)], center: .center))
                Canvas { context, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    for row in 0..<4 {
                        let r = d / 2 - band * (0.12 + CGFloat(row) * 0.2)
                        let count = Int(2 * .pi * r / 3.4)
                        for i in 0..<count {
                            let a = Double(i) / Double(count) * 2 * .pi
                            let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                            context.fill(Path(ellipseIn: CGRect(x: p.x - 0.9, y: p.y - 0.9, width: 1.8, height: 1.8)), with: .color(finish == .black ? .white.opacity(0.6) : .black.opacity(0.55)))
                        }
                    }
                }
                if finish == .black {
                    Circle().strokeBorder(LinearGradient(colors: [Color(white: 0.75), Color(white: 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                }
                Circle().strokeBorder(LinearGradient(colors: finish == .black ? [Color(white: 0.14), Color(white: 0.05)] : [Color(red: 0.95, green: 0.8, blue: 0.45), Color(red: 0.6, green: 0.45, blue: 0.2)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                    .padding(band - 0.5)
                Circle().fill(Color(white: 0.1)).padding(band - 0.5)
                Canvas { context, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    for i in 1..<12 {
                        let r = disc / 2 * CGFloat(i) / 12
                        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.05)), lineWidth: 2)
                    }
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        }
        .allowsHitTesting(false)
    }
}

/// Long S-shaped arm hanging from its pivot; the counterweight sits behind the pivot and turns with it.
private struct Tonearm: View {
    let length: CGFloat
    @Environment(\.deckFinish) private var finish

    var body: some View {
        ZStack(alignment: .top) {
            // Counterweight.
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(LinearGradient(colors: finish == .black ? [Color(white: 0.08), Color(white: 0.3), Color(white: 0.06)] : [Color(white: 0.6), Color(white: 0.97), Color(white: 0.55)], startPoint: .leading, endPoint: .trailing))
                .overlay(VStack(spacing: 3) { ForEach(0..<4, id: \.self) { _ in Rectangle().fill(.black.opacity(0.2)).frame(height: 1) } })
                .frame(width: 17, height: length * 0.085)
                .offset(y: -length * 0.14)
            Capsule().fill(finish == .black ? Color(white: 0.2) : Color(white: 0.75)).frame(width: 5, height: length * 0.08).offset(y: -length * 0.06)
            Path { p in
                p.move(to: CGPoint(x: 15, y: 0))
                p.addCurve(to: CGPoint(x: 15, y: length * 0.86),
                           control1: CGPoint(x: 26, y: length * 0.4), control2: CGPoint(x: 2, y: length * 0.6))
            }
            .stroke(LinearGradient(colors: finish == .black ? [Color(white: 0.42), Color(white: 0.1)] : [Color(white: 0.98), Color(white: 0.62)], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round))
            // Headshell, finger lift and cartridge.
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(colors: finish == .black ? [Color(white: 0.8), Color(white: 0.45)] : [Color(white: 0.25), Color(white: 0.05)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 16, height: length * 0.14)
                .overlay(alignment: .topTrailing) { Capsule().fill(Color(white: 0.7)).frame(width: 9, height: 3).offset(x: 8, y: 6) }
                .offset(y: length * 0.84)
            RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.85)).frame(width: 9, height: length * 0.035)
                .offset(y: length * 0.94)
        }
        .frame(width: 30, height: length, alignment: .top)
        .shadow(color: .black.opacity(0.4), radius: 4, x: 4, y: 5)
    }
}

/// Black vinyl with grooves and a cover-art label.
struct DiscView: View {
    let cover: NSImage?
    let tint: Color
    /// The user's own pictures, in place of the cover on the label and the black vinyl.
    var art: RecordArt = .none

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                // Pressed vinyl: a touch lighter towards the middle, darkest at the rim.
                Circle().fill(RadialGradient(colors: [Color(white: 0.1), Color(white: 0.045), Color(white: 0.025)],
                                             center: .center, startRadius: d * 0.18, endRadius: d * 0.5))
                if let vinyl = art.vinyl {
                    // Picture disc: the image under the grooves, a little dimmed so they still read.
                    ZStack {
                        Image(nsImage: vinyl).resizable().scaledToFill()
                            .frame(width: d, height: d)
                            .scaleEffect(art.vinylFit.scale)
                            .offset(x: art.vinylFit.x * d, y: art.vinylFit.y * d)
                        Color.black.opacity(0.18)
                    }
                    .frame(width: d, height: d)
                    .clipShape(Circle())
                }
                Canvas { context, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    func ring(_ r: CGFloat, _ color: Color, _ width: CGFloat) {
                        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                       with: .color(color), lineWidth: width)
                    }
                    // Grooves, outer 0.47 to inner 0.215 of the diameter, with smooth gaps between songs.
                    let fine = d > 200
                    let count = fine ? 150 : 24
                    let gaps: [CGFloat] = [0.17, 0.38, 0.55, 0.74, 0.88]
                    var seed: UInt64 = 0x9E3779B97F4A7C15
                    for i in 0..<count {
                        let f = CGFloat(i) / CGFloat(count - 1)
                        if gaps.contains(where: { abs($0 - f) < (fine ? 0.012 : 0.03) }) { continue }
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let jitter = Double(seed >> 40) / Double(1 << 24)
                        ring(d * (0.47 - 0.255 * f), .white.opacity(0.025 + 0.045 * jitter), fine ? 0.5 : 0.7)
                    }
                    // Edges of the song gaps catch a little more light.
                    for g in gaps {
                        let r = d * (0.47 - 0.255 * g)
                        ring(r + d * 0.003, .white.opacity(0.1), 0.6)
                        ring(r - d * 0.003, .white.opacity(0.06), 0.6)
                    }
                    // Lead-in and run-out edges.
                    ring(d * 0.475, .white.opacity(0.12), 0.8)
                    ring(d * 0.21, .white.opacity(0.1), 0.8)
                    ring(d * 0.198, .white.opacity(0.05), 0.6)
                    // Bevelled rim.
                    ring(d * 0.497, .white.opacity(0.16), 1)
                }
                label(d)
                Circle().fill(Color(white: 0.04)).frame(width: d * 0.02, height: d * 0.02)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func label(_ d: CGFloat) -> some View {
        Group {
            if let image = art.label {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: d * 0.36, height: d * 0.36)
                    .scaleEffect(art.labelFit.scale)
                    .offset(x: art.labelFit.x * d * 0.36, y: art.labelFit.y * d * 0.36)
            } else if let cover {
                Image(nsImage: cover).resizable().scaledToFill()
            } else {
                ZStack {
                    tint
                    // Off-centre mark, so a plain label visibly turns.
                    Capsule().fill(.white.opacity(0.5)).frame(width: d * 0.1, height: d * 0.012).offset(y: -d * 0.1)
                }
            }
        }
        .frame(width: d * 0.36, height: d * 0.36)
        // Printed paper: a faint ring near the edge and a soft dome of light.
        .overlay(Circle().inset(by: d * 0.012).strokeBorder(.white.opacity(0.28), lineWidth: 0.7))
        .overlay(RadialGradient(colors: [.white.opacity(0.1), .clear, .black.opacity(0.22)],
                                center: .center, startRadius: 0, endRadius: d * 0.18))
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.black.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 1)
    }
}

/// Light reflection; it stays still while the disc turns.
/// Light on the grooves. It stays still while the record turns beneath it, like a lamp on real vinyl.
struct DiscSheen: View {
    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                // Broad soft glow and a narrow bright streak, on opposite sides.
                Circle().fill(AngularGradient(stops: [
                    .init(color: .clear, location: 0.0), .init(color: .white.opacity(0.1), location: 0.09),
                    .init(color: .clear, location: 0.2), .init(color: .clear, location: 0.5),
                    .init(color: .white.opacity(0.08), location: 0.59), .init(color: .clear, location: 0.7),
                    .init(color: .clear, location: 1.0),
                ], center: .center, angle: .degrees(-20)))
                Circle().fill(AngularGradient(stops: [
                    .init(color: .clear, location: 0.0), .init(color: Color(red: 0.85, green: 0.9, blue: 1).opacity(0.22), location: 0.085),
                    .init(color: .clear, location: 0.12), .init(color: .clear, location: 0.55),
                    .init(color: Color(red: 1, green: 0.93, blue: 0.85).opacity(0.16), location: 0.585), .init(color: .clear, location: 0.62),
                    .init(color: .clear, location: 1.0),
                ], center: .center, angle: .degrees(-20)))
            }
            // Only on the grooves, not the paper label.
            .mask(
                Circle().strokeBorder(.white, lineWidth: d * 0.305)
                    .blur(radius: d * 0.01)
            )
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
    }
}

/// Spins a pre-rendered disc with Core Animation, so a turning record costs almost nothing.
private struct SpinningDisc: NSViewRepresentable {
    let cover: NSImage?
    let tint: Color
    let art: RecordArt
    let key: String
    let side: CGFloat
    let spinning: Bool

    func makeNSView(context: Context) -> DiscLayerView { DiscLayerView() }

    private static var cache: [(id: String, image: CGImage)] = []

    private static func contentID(cover: NSImage?, art: RecordArt, key: String, side: CGFloat) -> String {
        "\(key)-\(cover.map { "\(ObjectIdentifier($0))" } ?? "none")-\(art.id)-\(side)"
    }

    /// The record drawn at full detail, kept for the last few songs so it is never drawn twice in a row.
    @MainActor
    static func image(cover: NSImage?, tint: Color, art: RecordArt, key: String, side: CGFloat) -> CGImage? {
        let id = contentID(cover: cover, art: art, key: key, side: side)
        if let hit = cache.first(where: { $0.id == id }) { return hit.image }
        let renderer = ImageRenderer(content: DiscView(cover: cover, tint: tint, art: art).frame(width: side, height: side))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        cache.insert((id, image), at: 0)
        if cache.count > 6 { cache.removeLast() }
        return image
    }

    func updateNSView(_ view: DiscLayerView, context: Context) {
        let id = Self.contentID(cover: cover, art: art, key: key, side: side)
        if view.contentID != id {
            if !view.contentID.hasPrefix(key + "-") { view.resetAngle() }
            view.contentID = id
            view.show(Self.image(cover: cover, tint: tint, art: art, key: key, side: side))
        }
        view.setSpinning(spinning)
    }

    final class DiscLayerView: NSView {
        /// One turn at 33⅓ rpm.
        private static let turn = 1.8
        var contentID = ""
        private let disc = CALayer()
        private var spinning = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(disc)
            disc.speed = 0
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.bounds = bounds
            disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, disc.animation(forKey: "spin") == nil else { return }
            addSpin()
        }

        /// Back to upright, the way a freshly placed record lies.
        func resetAngle() {
            disc.removeAnimation(forKey: "spin")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.timeOffset = 0
            disc.beginTime = disc.superlayer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
            CATransaction.commit()
            if window != nil { addSpin() }
        }

        private func addSpin() {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = Self.turn
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            disc.add(spin, forKey: "spin")
        }

        func show(_ image: CGImage?) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.contents = image
            CATransaction.commit()
        }

        /// Seconds a real platter takes to reach speed, and to coast to a stop.
        private static let spinUp = 0.5
        private static let spinDown = 1.6
        private var ramp: Timer?
        private var rampStart = CACurrentMediaTime()
        private var rampFrom: Float = 0

        func setSpinning(_ on: Bool) {
            guard on != spinning else { return }
            spinning = on
            ramp?.invalidate()
            rampFrom = disc.speed
            rampStart = CACurrentMediaTime()
            ramp = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated { self?.stepRamp(timer) ?? timer.invalidate() }
            }
        }

        /// Speed changes steadily, like a motor pulling the platter up or friction slowing it down.
        private func stepRamp(_ timer: Timer) {
            let target: Float = spinning ? 1 : 0
            let span = abs(target - rampFrom) * Float(spinning ? Self.spinUp : Self.spinDown)
            let t = span > 0 ? min(Float(CACurrentMediaTime() - rampStart) / span, 1) : 1
            setSpeed(rampFrom + (target - rampFrom) * t)
            if t >= 1 { timer.invalidate() }
        }

        /// Changes speed while keeping the disc's current angle.
        private func setSpeed(_ speed: Float) {
            let local = disc.convertTime(CACurrentMediaTime(), from: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.speed = speed
            disc.timeOffset = local
            disc.beginTime = disc.superlayer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
            CATransaction.commit()
        }
    }
}

/// Renders the scene to a PNG for checking the look without screen-recording permission.
@MainActor
enum LPSnapshot {
    /// Typing and timing screens; presses Space three times. Never touches the real Music app.
    private static func editor(_ model: LPModel, _ path: String) {
        let words = (0..<12).map { LyricLine(time: nil, text: "Sample lyric line \($0)") }
        for (name, timing) in [("typing", nil), ("timing", words)] as [(String, [LyricLine]?)] {
            let window = NSWindow(contentViewController: NSHostingController(rootView: LyricsEditor(model: model, track: model.tracks[3], timing: timing) {}))
            window.styleMask = [.titled, .closable]
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            pause(1)
            if timing != nil {
                for _ in 0..<3 {
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        window.sendEvent(NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
                        )!)
                    }
                    pause(0.6)
                }
            }
            capture(window, path + "-\(name).png")
            window.orderOut(nil)
        }
    }

    /// Made-up records with drawn sleeves, for the README picture.
    private static func showcase(_ model: LPModel, _ app: AppModel) {
        model.playlists = ["Late Night", "Sunday Morning", "Road Trip", "Jazz Corner", "Focus", "Rainy Days"]
            .enumerated().map { Playlist(id: "\($0.offset)", name: $0.element) }
        model.playlist = model.playlists[0]
        let titles = ["Neon Harbor", "Slow Orbit", "Paper Moons", "Golden Hour", "Velvet Static", "Night Bus",
                      "Glass Garden", "Low Tide", "Polaroid Summer", "Blue Hallway", "Echo Park", "Soft Machines",
                      "Afterglow", "City Rain", "Northern Line", "Cassette Heart", "Sunday Drive", "Wild Honey",
                      "Pale Fire", "Room 204", "Weekend Radio", "Lemon Light", "Quiet Storm", "Starlit Diner"]
        let artists = ["The Midnight Tapes", "Mira Sol", "Low Lanterns", "June & the Waves", "Kite Club", "Ola Bloom"]
        model.tracks = titles.enumerated().map { Track(id: "\($0.offset)", title: $0.element, artist: artists[$0.offset % artists.count]) }
        let palettes: [[NSColor]] = [
            [#colorLiteral(red: 0.98, green: 0.45, blue: 0.3, alpha: 1), #colorLiteral(red: 0.99, green: 0.8, blue: 0.4, alpha: 1), #colorLiteral(red: 0.2, green: 0.1, blue: 0.3, alpha: 1)],
            [#colorLiteral(red: 0.1, green: 0.2, blue: 0.4, alpha: 1), #colorLiteral(red: 0.4, green: 0.75, blue: 0.9, alpha: 1), #colorLiteral(red: 0.95, green: 0.95, blue: 0.9, alpha: 1)],
            [#colorLiteral(red: 0.93, green: 0.9, blue: 0.82, alpha: 1), #colorLiteral(red: 0.85, green: 0.25, blue: 0.2, alpha: 1), #colorLiteral(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)],
            [#colorLiteral(red: 0.2, green: 0.45, blue: 0.35, alpha: 1), #colorLiteral(red: 0.95, green: 0.75, blue: 0.5, alpha: 1), #colorLiteral(red: 0.98, green: 0.93, blue: 0.85, alpha: 1)],
            [#colorLiteral(red: 0.55, green: 0.3, blue: 0.75, alpha: 1), #colorLiteral(red: 1, green: 0.55, blue: 0.7, alpha: 1), #colorLiteral(red: 0.15, green: 0.1, blue: 0.25, alpha: 1)],
            [#colorLiteral(red: 0.95, green: 0.8, blue: 0.2, alpha: 1), #colorLiteral(red: 0.15, green: 0.15, blue: 0.2, alpha: 1), #colorLiteral(red: 0.9, green: 0.4, blue: 0.2, alpha: 1)],
            [#colorLiteral(red: 0.75, green: 0.88, blue: 0.85, alpha: 1), #colorLiteral(red: 0.2, green: 0.5, blue: 0.55, alpha: 1), #colorLiteral(red: 0.98, green: 0.6, blue: 0.45, alpha: 1)],
        ]
        func sleeve(_ i: Int) -> NSImage {
            let c = palettes[(i * 3) % palettes.count]
            return NSImage(size: NSSize(width: 300, height: 300), flipped: false) { r in
                c[0].setFill(); r.fill()
                switch i % 5 {
                case 0:  // sun over the sea
                    c[1].setFill(); NSBezierPath(ovalIn: NSRect(x: 75, y: 110, width: 150, height: 150)).fill()
                    c[2].setFill(); for k in 0..<6 { NSRect(x: 0, y: k * 18, width: 300, height: 9 + k).fill() }
                case 1:  // rings
                    for k in (0..<6).reversed() {
                        (k % 2 == 0 ? c[1] : c[2]).setFill()
                        let d = CGFloat(40 + k * 42); NSBezierPath(ovalIn: NSRect(x: 150 - d / 2, y: 150 - d / 2, width: d, height: d)).fill()
                    }
                case 2:  // stripes
                    for k in 0..<10 { (k % 2 == 0 ? c[1] : c[2]).setFill(); NSRect(x: CGFloat(k) * 30, y: 0, width: 15, height: 300).fill() }
                    c[0].setFill(); NSBezierPath(ovalIn: NSRect(x: 90, y: 90, width: 120, height: 120)).fill()
                case 3:  // split
                    let path = NSBezierPath(); path.move(to: .zero); path.line(to: NSPoint(x: 300, y: 0)); path.line(to: NSPoint(x: 300, y: 300)); path.close()
                    c[1].setFill(); path.fill()
                    c[2].setFill(); NSRect(x: 40, y: 40, width: 60, height: 60).fill()
                default:  // dots
                    for x in 0..<5 { for y in 0..<5 {
                        ((x + y) % 2 == 0 ? c[1] : c[2]).setFill()
                        NSBezierPath(ovalIn: NSRect(x: 20 + x * 56, y: 20 + y * 56, width: 40, height: 40)).fill()
                    } }
                }
                return true
            }
        }
        model.covers = Dictionary(uniqueKeysWithValues: model.tracks.indices.map { ("\($0)", sleeve($0)) })
        model.current = model.tracks[0]
        model.currentCover = model.covers["0"]
        app.previewStatus(NowPlaying(state: .playing, trackID: "0", title: titles[0], artist: artists[0], position: 71, duration: 228))
        model.preview([
            (52, "Streetlights hum a minor key"), (58, "The harbor's breathing slow"), (64, "You said we'd drive until the sea"),
            (70, "Turns gold and lets us go"), (76, "So put the needle on the groove"), (82, "And leave the night undone"),
            (88, "We're neon on the water"), (94, "Waiting for the sun"),
        ].map { LyricLine(time: Double($0.0), text: $0.1) })
    }

    static func write(to path: String) {
        let app = AppModel()
        let model = LPModel(app: app)
        model.snapshot = true
        model.shelfShown = ProcessInfo.processInfo.environment["LP_SHELF"] != "0"
        // Accessory, so windows can be shown.
        NSApplication.shared.setActivationPolicy(.accessory)
        model.playlists = ["Favorites", "2024", "Mix", "Ballad", "Favorite", "Fifa"].enumerated().map { Playlist(id: "\($0.offset)", name: $0.element) }
        model.playlist = model.playlists[2]
        model.tracks = (0..<40).map { Track(id: "\($0)", title: "Song Title \($0)", artist: "Artist \($0 % 9)") }
        for (i, hue) in stride(from: 0.0, to: 1, by: 0.05).enumerated() {
            model.covers["\(i)"] = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
                NSGradient(starting: NSColor(hue: hue, saturation: 0.6, brightness: 0.8, alpha: 1),
                           ending: NSColor(hue: hue + 0.15, saturation: 0.7, brightness: 0.3, alpha: 1))?.draw(in: rect, angle: 60)
                return true
            }
        }
        if ProcessInfo.processInfo.environment["LP_SNOW"] != nil { model.playlist = Playlist(id: "x", name: "christmas") }
        model.current = model.tracks[3]
        model.currentCover = model.covers["3"]
        app.previewStatus(NowPlaying(
            state: .playing, trackID: "3", title: "Song Title 3", artist: "Artist 3", position: 92, duration: 214
        ))
        if let finish = ProcessInfo.processInfo.environment["LP_FINISH"].flatMap(DeckFinish.init(rawValue:)) { model.finish = finish }
        model.lyricsOn = ProcessInfo.processInfo.environment["LP_LYRICS"] != nil
        model.preview((0..<24).map { LyricLine(time: Double($0) * 10, text: "Sample lyric line \($0) goes here") })
        if ProcessInfo.processInfo.environment["LP_SHOWCASE"] != nil { showcase(model, app) }
        model.backdrop = model.currentCover.flatMap { CoverCache.blurred($0) }
        if ProcessInfo.processInfo.environment["LP_ART"] != nil {
            func sample(_ a: NSColor, _ b: NSColor) -> NSImage {
                NSImage(size: NSSize(width: 400, height: 400), flipped: false) { rect in
                    NSGradient(starting: a, ending: b)?.draw(in: rect, angle: 35)
                    NSColor.white.withAlphaComponent(0.8).setFill()
                    for i in 0..<6 { NSBezierPath(ovalIn: NSRect(x: 40 + i * 55, y: 60 + (i % 3) * 90, width: 50, height: 50)).fill() }
                    return true
                }
            }
            model.previewArt(RecordArt(label: sample(.systemYellow, .systemRed), vinyl: sample(.systemPink, .systemIndigo),
                                       vinylFit: ArtFit(scale: 1.6, x: 0.15, y: 0)), for: "3")
        }
        if ProcessInfo.processInfo.environment["LP_RECORD"] != nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: RecordEditor(model: model, track: model.tracks[3], close: {},
                                                                                          hover: ProcessInfo.processInfo.environment["LP_RECORD"].flatMap(RecordPart.init(rawValue:)),
                                                                                          editing: ProcessInfo.processInfo.environment["LP_FIT"].flatMap(RecordPart.init(rawValue:)))))
            window.styleMask = [.titled, .closable]
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            pause(1)
            capture(window, path + "-record.png")
            return
        }
        if ProcessInfo.processInfo.environment["LP_EDITOR"] != nil { return editor(model, path) }
        let view = LPView(model: model, app: app, insets: EdgeInsets(top: 33, leading: 0, bottom: 99, trailing: 0), snapshot: true)
            .frame(width: 1512, height: 982)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        // Covered windows hold their snow still.
        if ProcessInfo.processInfo.environment["LP_SNOW"] != nil {
            window.level = .floating
            window.ignoresMouseEvents = true
        }
        window.setFrameOrigin(.zero)
        window.orderFrontRegardless()
        pause(1.5)
        if ProcessInfo.processInfo.environment["LP_SNOW"] != nil { capture(window, path + "-early.png"); pause(2) }
        func find(_ view: NSView) -> RailInput.InputView? {
            (view as? RailInput.InputView) ?? view.subviews.lazy.compactMap(find).first
        }
        guard let rail = find(host) else { return print("no rail input") }
        func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 99 + 110), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )!
        }
        capture(window, path + "-rest.png")
        // Holds a drag without letting go, so the real Music app is left alone.
        if let drag = ProcessInfo.processInfo.environment["LP_DRAG"] {
            let v = drag.split(separator: ",").compactMap { Double($0) }
            func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
                window.sendEvent(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 982 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                )!)
                pause(0.05)
            }
            send(.leftMouseDown, v[0], v[1])
            for i in 1...10 { send(.leftMouseDragged, v[0] + (v[2] - v[0]) * Double(i) / 10, v[1] + (v[3] - v[1]) * Double(i) / 10) }
            pause(0.5)
            capture(window, path + "-drag.png")
            return
        }
        rail.mouseMoved(with: event(.mouseMoved, 800))
        pause(0.8)
        capture(window, path + "-hover.png")
        rail.mouseDown(with: event(.leftMouseDown, 800))
        rail.mouseUp(with: event(.leftMouseUp, 800))
        pause(Double(ProcessInfo.processInfo.environment["LP_FLYAT"] ?? "") ?? 0.45)
        capture(window, path + "-fly.png")
    }

    private static func pause(_ seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// An app may capture its own windows without permission; the call is hidden from newer SDKs.
    private static func capture(_ window: NSWindow, _ path: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return print("no capture") }
        let call = unsafeBitCast(symbol, to: Capture.self)
        guard let image = call(.null, 8, UInt32(window.windowNumber), 1 | 16)?.takeRetainedValue() else { return print("capture failed") }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
