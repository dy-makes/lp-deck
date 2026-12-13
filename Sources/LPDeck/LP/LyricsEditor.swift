import MusicCore
import SwiftUI

/// Window for typing in a song's lyrics and tapping their timing along with the music.
struct LyricsEditor: View {
    @ObservedObject var model: LPModel
    let track: Track
    let close: () -> Void

    @State private var text: String
    @State private var isOwn: Bool
    @State private var error: String?
    /// Lines being timed; `nil` while typing.
    @State private var lines: [LyricLine]?
    /// Lines tapped so far, in order.
    @State private var tapped: [Int] = []
    @FocusState private var tapping: Bool

    init(model: LPModel, track: Track, timing: [LyricLine]? = nil, close: @escaping () -> Void) {
        _lines = State(initialValue: timing)
        self.model = model
        self.track = track
        self.close = close
        if case .found(let lyrics) = model.lyrics, model.current?.id == track.id {
            _text = State(initialValue: LyricsStore.text(lyrics.lines))
            _isOwn = State(initialValue: lyrics.origin == .own)
        } else {
            _text = State(initialValue: "")
            _isOwn = State(initialValue: false)
        }
    }

    private var next: Int { lines.map { all in all.firstIndex { $0.time == nil } ?? all.count } ?? 0 }
    private var untimed: Int { lines?.filter { $0.time == nil }.count ?? 0 }
    /// Some lines have stamps and some do not.
    private var isMixed: Bool {
        let all = LyricsService.mixed(text)
        return all.contains { $0.time == nil } && all.contains { $0.time != nil }
    }
    private var onAir: Bool { model.playing?.trackID == track.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.title3.bold()).lineLimit(1)
                Text(track.artist).foregroundStyle(.secondary).lineLimit(1)
            }
            if let lines { timing(lines) } else { typing }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .padding(22)
        .frame(width: 520, height: 600)
    }

    // MARK: Typing

    private var typing: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paste lyrics one line at a time. Timestamps like [00:12.34] are kept as-is.")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(size: 14)).lineSpacing(4)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            if LyricsService.read(text).contains(where: { $0.time != nil }) {
                HStack {
                    Text("Out of sync?").font(.callout).foregroundStyle(.secondary)
                    Button("One Line Earlier") { shift(earlier: true) }
                    Button("One Line Later") { shift(earlier: false) }
                }
            }
            HStack {
                if isOwn {
                    Button("Delete My Lyrics") {
                        attempt {
                            try model.removeOwnLyrics(id: track.id)
                            close()
                        }
                    }
                }
                Spacer()
                Button("Save") { save(LyricsService.read(text)) }.disabled(isBlank || isMixed)
                Button("Sync Timing") { startTiming() }.buttonStyle(.borderedProminent).disabled(isBlank || !onAir)
            }
            if isMixed { Text("Some lines have no timestamp. Sync Timing will only time those lines.").font(.callout).foregroundStyle(.secondary) }
            if !onAir { Text("Play this song to sync timing").font(.callout).foregroundStyle(.secondary) }
        }
    }

    private var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Moves every stamp over by one line; the line left without one gets a guess.
    private func shift(earlier: Bool) {
        let all = LyricsService.read(text).filter { $0.time != nil }
        let times = all.compactMap(\.time)
        guard times.count > 1 else { return }
        var moved = times
        if earlier {
            let first: Double = max(0, 2 * times[0] - times[1])
            moved.removeLast()
            moved.insert(first, at: 0)
        } else {
            let last = times.count - 1
            let end: Double = 2 * times[last] - times[last - 1]
            moved.removeFirst()
            moved.append(end)
        }
        text = LyricsStore.text(zip(moved, all).map { LyricLine(time: $0, text: $1.text) })
    }

    // MARK: Timing

    private func timing(_ lines: [LyricLine]) -> some View {
        VStack(spacing: 14) {
            Text("Press Space the moment the blue line's first word starts, not when it ends. Press ← to undo.")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(lines.indices, id: \.self) { i in
                            HStack(alignment: .firstTextBaseline) {
                                Text(i == next ? "Next ▶" : lines[i].time.map(stamp) ?? "--:--")
                                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
                                Text(lines[i].text)
                                    .font(.system(size: i == next - 1 ? 19 : 15, weight: i == next - 1 || i == next ? .bold : .regular))
                                    .foregroundStyle(i == next ? Color.accentColor : i == next - 1 ? .primary : .secondary)
                            }
                            .id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 20)
                }
                .onChange(of: next) { _, i in withAnimation { proxy.scrollTo(min(i, lines.count - 1), anchor: .center) } }
            }
            if !onAir { Text("The song changed. Play this song again.").foregroundStyle(.red) }
            HStack {
                Button("Back") { self.lines = nil }
                Button("Undo Line") { undo() }.disabled(tapped.isEmpty)
                Spacer()
                Text("\(tapped.count) / \(tapped.count + untimed)").monospacedDigit().foregroundStyle(.secondary)
                if next < lines.count {
                    Button("Now!") { tap() }.buttonStyle(.borderedProminent).disabled(!onAir)
                } else {
                    Button("Save") { save(lines) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($tapping)
        .onKeyPress(.space) {
            tap()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            undo()
            return .handled
        }
        .onAppear { tapping = true }
    }

    /// Plays from just before the first line without a time.
    private func startTiming() {
        let all = LyricsService.mixed(text)
        guard !all.isEmpty else { return }
        error = nil
        tapped = []
        // Finished lyrics start over; otherwise the lines that have a time keep it.
        let keep = isMixed
        let start = keep ? all : all.map { LyricLine(time: nil, text: $0.text) }
        lines = start
        let first = start.firstIndex { $0.time == nil } ?? 0
        let from = first > 0 ? max(0, (start[first - 1].time ?? 0) - 2) : 0
        model.seek(to: from, resume: true)
    }

    /// Fingers run about 0.3 s behind the voice.
    private func tap() {
        let i = next
        guard var all = lines, i < all.count, onAir, model.scrub == nil else { return }
        let floor = i > 0 ? (all[i - 1].time ?? 0) + 0.05 : 0
        all[i] = LyricLine(time: max(model.estimatedPosition - 0.3, floor), text: all[i].text)
        lines = all
        tapped.append(i)
    }

    /// Steps back a line and rewinds a little, so it can be tapped again.
    private func undo() {
        guard var all = lines, onAir, let i = tapped.popLast() else { return }
        let time = all[i].time ?? 0
        all[i] = LyricLine(time: nil, text: all[i].text)
        lines = all
        model.seek(to: max(0, time - 3))
    }

    private func save(_ result: [LyricLine]) {
        attempt {
            try model.saveLyrics(result, id: track.id)
            close()
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { self.error = "Couldn't save: \(error.localizedDescription)" }
    }

    private func stamp(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
}
