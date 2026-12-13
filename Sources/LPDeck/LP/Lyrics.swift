import AppKit
import SwiftUI

struct LyricLine: Equatable {
    /// Seconds from the start; `nil` for lyrics without timing.
    let time: Double?
    let text: String
}

struct Lyrics: Equatable {
    enum Origin: String {
        /// Typed in by the user.
        case own
        /// Found under this artist's name.
        case exact
        /// Same title and length, but the artist is spelled differently: may be another song.
        case guess
        /// Stored in the song itself.
        case embedded
    }

    let lines: [LyricLine]
    let origin: Origin
    var timed: Bool { lines.contains { $0.time != nil } }
}

enum LyricsState: Equatable {
    case idle, loading, missing, failed
    case found(Lyrics)
}

/// Lyrics files: the user's own in Application Support, downloaded ones in Caches.
enum LyricsStore {
    private static func folder(_ base: FileManager.SearchPathDirectory, _ name: String) -> URL {
        let url = FileManager.default.urls(for: base, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func file(_ id: String, _ origin: Lyrics.Origin) -> URL {
        origin == .own
            ? folder(.applicationSupportDirectory, "LPDeck/lyrics").appendingPathComponent("\(id).lrc")
            : folder(.cachesDirectory, "local.lpdeck/lyrics").appendingPathComponent("\(id).\(origin.rawValue).lrc")
    }

    static func load(_ id: String) -> Lyrics? {
        for origin in [Lyrics.Origin.own, .exact, .guess] {
            if let text = try? String(contentsOf: file(id, origin), encoding: .utf8) {
                return Lyrics(lines: LyricsService.read(text), origin: origin)
            }
        }
        return nil
    }

    static func save(_ lyrics: Lyrics, id: String) throws {
        try text(lyrics.lines).write(to: file(id, lyrics.origin), atomically: true, encoding: .utf8)
    }

    /// Own lyrics go to the Trash, since they were typed by hand.
    static func removeOwn(_ id: String) throws {
        try FileManager.default.trashItem(at: file(id, .own), resultingItemURL: nil)
    }

    static func text(_ lines: [LyricLine]) -> String {
        lines.map { line in
            guard let t = line.time else { return line.text }
            let hundredths = Int((t * 100).rounded())
            return String(format: "[%02d:%02d.%02d]", hundredths / 6000, hundredths / 100 % 60, hundredths % 100) + line.text
        }.joined(separator: "\n")
    }
}

/// Looks lyrics up at lrclib.net; sends only the song's title and artist.
enum LyricsService {
    private static let maxDurationGap = 4.0
    private static let maxGuessGap = 2.0

    private struct Entry: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    /// `nil` when nobody has written them down. Throws when the site cannot be reached.
    static func find(title: String, artist: String, duration: Double) async throws -> Lyrics? {
        // "Song (feat. X)" is often filed as just "Song".
        let short = bare(title)
        func near(_ entries: [Entry], _ gap: Double) -> [Entry] {
            // Another version of the song has other timing.
            entries.filter { abs(($0.duration ?? 0) - duration) <= gap }
                .sorted { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
        }
        // "(Twin Version)" and "(Twin Ver.)" are one recording, and not the plain song.
        if let mark = version(title) {
            let spellings = [title, title.replacingOccurrences(of: #"\bversion\b"#, with: "Ver.", options: [.regularExpression, .caseInsensitive])]
            var pool: [Entry] = []
            for name in spellings[0] == spellings[1] ? [title] : spellings {
                pool += try await search(["track_name": name])
            }
            let same = near(pool, maxGuessGap).filter {
                version($0.trackName ?? "") == mark && key($0.trackName ?? "") == key(title)
                    && plausible($0.artistName ?? "", artist) && !($0.syncedLyrics ?? "").isEmpty
            }
            // Some uploads carry another version's words, so the commoner language wins.
            let (hangul, other) = (same.filter { isHangul($0) }, same.filter { !isHangul($0) })
            let most = hangul.count > other.count ? hangul : other
            if let pick = most.first {
                return Lyrics(lines: read(pick.syncedLyrics ?? ""), origin: most.count >= 3 ? .exact : .guess)
            }
        }
        var best: Lyrics?
        func take(_ entries: [Entry], _ origin: Lyrics.Origin) -> Lyrics? {
            if let synced = entries.first(where: { !($0.syncedLyrics ?? "").isEmpty }) {
                return Lyrics(lines: read(synced.syncedLyrics ?? ""), origin: origin)
            }
            if best == nil, let words = entries.first(where: { !($0.plainLyrics ?? "").isEmpty }) {
                best = Lyrics(lines: read(words.plainLyrics ?? ""), origin: origin)
            }
            return nil
        }
        for name in short == title ? [title] : [title, short] {
            let entries = near(try await search(["track_name": name, "artist_name": artist]), maxDurationGap)
            let matching = entries.filter { version($0.trackName ?? "") == version(title) }
            if let found = take(matching, .exact) { return found }
            if let found = take(entries, .guess) { return found }
        }
        // Artists are often filed in the other alphabet (프라이머리 / Primary).
        let others = try await search(["track_name": short]).filter { key($0.trackName ?? "") == key(title) && plausible($0.artistName ?? "", artist) }
        if let found = take(near(others, maxGuessGap), .guess) { return found }
        // Or filed under an English title with this one in brackets: "Ring Back Tone (통화연결음)".
        let bracketed = try await search(["q": short]).filter { names(of: $0.trackName ?? "").contains(key(title)) }
        return take(near(bracketed, maxGuessGap), .guess) ?? best
    }

    /// A title and what its brackets hold, compared the same way as `key`.
    private static func names(of title: String) -> Set<String> {
        var all: Set<String> = [key(title)]
        for match in title.matches(of: #/[\(\[]([^\)\]]+)[\)\]]/#) { all.insert(letters(String(match.1))) }
        return all.subtracting([""])
    }

    /// One search result, for picking lyrics by hand.
    struct Candidate: Identifiable {
        let id = UUID()
        let title: String
        let artist: String
        let duration: Double
        let lyrics: Lyrics?
    }

    /// Everything the site has for `query`, synced lyrics first; nearest to `duration` first within each.
    static func candidates(_ query: String, duration: Double) async throws -> [Candidate] {
        try await search(["q": query]).compactMap { entry -> Candidate? in
            let synced = entry.syncedLyrics ?? "", plain = entry.plainLyrics ?? ""
            let text = synced.isEmpty ? plain : synced
            guard !text.isEmpty else { return nil }
            return Candidate(title: entry.trackName ?? "", artist: entry.artistName ?? "", duration: entry.duration ?? 0,
                             lyrics: Lyrics(lines: read(text), origin: .own))
        }
        .sorted {
            let (a, b) = ($0.lyrics?.timed == true, $1.lyrics?.timed == true)
            return a != b ? a : abs($0.duration - duration) < abs($1.duration - duration)
        }
    }

    /// Two names in the same alphabet that share nothing are different artists.
    private static func plausible(_ a: String, _ b: String) -> Bool {
        func korean(_ s: String) -> Bool { s.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
        guard korean(a) == korean(b) else { return true }
        let x = letters(a), y = letters(b)
        return !x.isEmpty && !y.isEmpty && (x.contains(y) || y.contains(x))
    }

    /// Which recording a title names, e.g. "twinver"; `nil` for the plain song.
    private static func version(_ s: String) -> String? {
        let pattern = #"[\(\[]([^\)\]]*)[\)\]]|\s[-–]\s(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let words = ["ver", "version", "remix", "live", "acoustic", "inst", "instrumental", "remaster", "remastered", "sped"]
        for match in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            for group in 1...2 {
                guard let range = Range(match.range(at: group), in: s) else { continue }
                let part = s[range].lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
                if part.contains(where: words.contains) { return part.map { $0 == "version" ? "ver" : $0 }.joined() }
            }
        }
        return nil
    }

    private static func isHangul(_ entry: Entry) -> Bool {
        (entry.syncedLyrics ?? "").unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count > 30
    }

    /// Without "(feat. …)" and the like.
    private static func bare(_ s: String) -> String {
        let cut = s.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]|\s[-–]\s.*\b(?i:ver|version|remix|live|acoustic|inst|remaster|remastered)\b.*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? s : cut
    }

    private static func letters(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private static func key(_ s: String) -> String { letters(bare(s)) }

    private static func search(_ query: [String: String]) async throws -> [Entry] {
        var url = URLComponents(string: "https://lrclib.net/api/search")!
        url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A literal "+" would be read as a space by the server.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url.url!, timeoutInterval: 15))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode([Entry].self, from: data)
    }

    /// Every line in the order written, with or without a stamp.
    static func mixed(_ text: String) -> [LyricLine] {
        plain(text).filter { !$0.text.isEmpty }.flatMap { line -> [LyricLine] in
            let timed = parse(line.text)
            return timed.isEmpty ? [line] : timed
        }
    }

    /// Timed lines when the text has stamps, plain lines otherwise.
    static func read(_ text: String) -> [LyricLine] {
        let timed = parse(text)
        return timed.isEmpty ? plain(text) : timed
    }

    static func plain(_ text: String) -> [LyricLine] {
        text.components(separatedBy: .newlines).map { LyricLine(time: nil, text: $0.trimmingCharacters(in: .whitespaces)) }
    }

    /// "[01:23.45] words"; a line may carry several stamps.
    static func parse(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for raw in lrc.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [Double] = []
            while let match = rest.prefixMatch(of: #/\s*\[(\d+):(\d+(?:\.\d+)?)\]/#) {
                times.append((Double(match.1) ?? 0) * 60 + (Double(match.2) ?? 0))
                rest = rest[match.range.upperBound...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { LyricLine(time: $0, text: text) }
        }
        return lines.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
    }
}

struct LyricsPanel: View {
    @ObservedObject var model: LPModel
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            footer
        }
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(.easeOut(duration: 0.2)) { hovering = inside } }
    }

    @ViewBuilder
    private var content: some View {
        switch model.lyrics {
        case .idle: note("Play a song to see lyrics")
        case .loading: note("Finding lyrics…")
        case .missing: note("No lyrics found for this song")
        case .failed: note("Couldn't reach the lyrics site")
        case .found(let lyrics):
            if lyrics.timed {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let now = model.estimatedPosition + 0.2
                    LyricLines(lines: lyrics.lines, active: lyrics.lines.lastIndex { ($0.time ?? .infinity) <= now }) { line in
                        if let t = line.time { model.seek(to: t) }
                    }
                }
            } else {
                LyricLines(lines: lyrics.lines, active: nil) { _ in }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch model.lyrics {
        case .missing:
            HStack(spacing: 8) {
                button("Find Lyrics") { model.findLyrics?() }
                button("Type Them In") { model.editLyrics?() }
            }
        case .found(let lyrics) where lyrics.origin != .own:
            // Downloaded lyrics can belong to another song of the same name.
            Button("Wrong lyrics? Find others") { model.findLyrics?() }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                // Only while the pointer is over the lyrics, so it never sits under the words.
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
        case .failed: button("Try Again") { Task { await model.loadLyrics() } }
        default: EmptyView()
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(.white.opacity(0.16))).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 16)).foregroundStyle(.white.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct LyricLines: View {
    let lines: [LyricLine]
    let active: Int?
    let onTap: (LyricLine) -> Void

    private var timed: Bool { lines.contains { $0.time != nil } }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i].text.isEmpty ? " " : lines[i].text)
                            .font(.system(size: timed ? 21 : 17, weight: timed ? .bold : .medium))
                            .foregroundStyle(.white.opacity(!timed ? 0.85 : i == active ? 1 : 0.35))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(lines[i]) }
                            .id(i)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: active)
                .padding(.vertical, timed ? 150 : 50)
            }
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                .init(color: .black, location: 0.84), .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom))
            .onAppear { if let active { proxy.scrollTo(active, anchor: .center) } }
            .onChange(of: active) { _, i in
                withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(i ?? 0, anchor: i == nil ? .top : .center) }
            }
            .onChange(of: lines) { proxy.scrollTo(0, anchor: .top) }
        }
    }
}
