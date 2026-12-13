import MusicCore
import SwiftUI

/// Search the lyrics site by hand and pick the right result; the pick is kept as this song's own lyrics.
struct LyricsSearch: View {
    @ObservedObject var model: LPModel
    let track: Track
    let close: () -> Void

    @State private var query: String
    @State private var results: [LyricsService.Candidate] = []
    @State private var chosen: LyricsService.Candidate.ID?
    @State private var status = ""
    @State private var busy = false

    init(model: LPModel, track: Track, close: @escaping () -> Void) {
        self.model = model
        self.track = track
        self.close = close
        _query = State(initialValue: track.title)
    }

    private var duration: Double { model.app.nowPlaying?.duration ?? 0 }
    private var pick: LyricsService.Candidate? { results.first { $0.id == chosen } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lyrics for “\(track.title)” · \(track.artist)").font(.headline).lineLimit(1)
            HStack {
                TextField("Song title, artist or a line of the words", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(search)
                Button("Search", action: search).disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(alignment: .top, spacing: 12) {
                List(results, selection: $chosen) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(item.artist).lineLimit(1)
                            Text(clock(item.duration)).monospacedDigit()
                            if item.lyrics?.timed == true { Text("Synced").foregroundStyle(.blue) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(item.id)
                }
                .frame(width: 280)
                ScrollView {
                    Text(pick.map { $0.lyrics?.lines.map(\.text).joined(separator: "\n") ?? "" } ?? "Pick a result to read it here.")
                        .foregroundStyle(pick == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
            }
            .frame(height: 320)
            HStack {
                Text(status).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: close)
                Button("Use These Lyrics", action: use).buttonStyle(.borderedProminent).disabled(pick == nil)
            }
        }
        .padding(16)
        .frame(width: 640)
        .onAppear(perform: search)
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        busy = true
        status = "Searching…"
        Task {
            do {
                results = try await LyricsService.candidates(text, duration: duration)
                chosen = results.first?.id
                status = results.isEmpty ? "Nothing found. Try the English title or the artist." : "\(results.count) found"
            } catch {
                status = "Couldn't reach the lyrics site"
            }
            busy = false
        }
    }

    private func use() {
        guard let lines = pick?.lyrics?.lines else { return }
        do {
            try model.saveLyrics(lines, id: track.id)
            close()
        } catch {
            status = "Couldn't save: \(error.localizedDescription)"
        }
    }

    private func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
