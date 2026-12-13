import AppKit
import Combine
import SwiftUI
import MusicCore

/// State of the LP scene: playlists, the records on the rail, and the record on the platter.
@MainActor
final class LPModel: ObservableObject {
    private static let retryInterval: Duration = .seconds(3)
    /// A track that vanishes this close to its end finished by itself.
    private static let endWindow = 4.0

    @Published var playlists: [Playlist] = []
    @Published var playlist: Playlist?
    @Published var tracks: [Track] = []
    @Published var covers: [String: NSImage] = [:]
    @Published var backdrop: NSImage?
    /// Record shown on the platter.
    @Published var current: Track?
    @Published var currentCover: NSImage?
    @Published var message: String?
    /// Waiting for Music to start the chosen record.
    @Published var loading = false

    /// Where the user is dragging the needle or the bar to, in seconds; `nil` when not dragging.
    @Published var scrub: Double?
    /// The needle was lifted off the record by hand.
    @Published var armParked = false
    @Published private(set) var lyrics: LyricsState = .idle
    @Published var lyricsOn = UserDefaults.standard.bool(forKey: Defaults.lpLyrics) {
        didSet { UserDefaults.standard.set(lyricsOn, forKey: Defaults.lpLyrics) }
    }

    /// Needle and crackle noises.
    /// Turntable colour, picked from the menu-bar menu.
    @Published var finish = DeckFinish(rawValue: UserDefaults.standard.string(forKey: Defaults.lpFinish) ?? "") ?? .silver {
        didSet { UserDefaults.standard.set(finish.rawValue, forKey: Defaults.lpFinish) }
    }
    /// Playlists and the record shelf at the bottom; hidden, the turntable moves to the middle.
    @Published var shelfShown = UserDefaults.standard.object(forKey: Defaults.lpShelf) as? Bool ?? true {
        didSet { UserDefaults.standard.set(shelfShown, forKey: Defaults.lpShelf) }
    }
    @Published var soundsOn = VinylSounds.shared.enabled {
        didSet { VinylSounds.shared.enabled = soundsOn }
    }

    /// The LP scene picks the next record itself, so shuffle and repeat live here, not in Music.
    @Published var shuffle = UserDefaults.standard.bool(forKey: Defaults.lpShuffle) {
        didSet { UserDefaults.standard.set(shuffle, forKey: Defaults.lpShuffle) }
    }
    @Published var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: Defaults.lpRepeat) ?? "") ?? .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: Defaults.lpRepeat) }
    }
    /// Records played in this queue, newest last, so Previous retraces a shuffle.
    private var history: [Track] = []

    /// The user's own record pictures, loaded from disk the first time each track is shown.
    @Published private(set) var recordArt: [String: RecordArt] = [:]
    private var artLoaded: Set<String> = []

    func art(for id: String) -> RecordArt {
        if let art = recordArt[id] { return art }
        if snapshot || artLoaded.contains(id) { return .none }
        artLoaded.insert(id)
        let art = RecordArtStore.load(id)
        guard art != .none else { return .none }
        // Not from inside a view update.
        DispatchQueue.main.async { self.recordArt[id] = art }
        return art
    }

    /// Moves or resizes a picture; saved to disk only when `save` is set (at the end of a drag).
    func setFit(_ fit: ArtFit, part: RecordPart, for id: String, save: Bool) {
        var art = recordArt[id] ?? RecordArtStore.load(id)
        art[fit: part] = fit
        recordArt[id] = art
        if save { RecordArtStore.saveFits(art, id: id) }
    }

    /// For snapshots: shows `art` without touching the disk.
    func previewArt(_ art: RecordArt, for id: String) { recordArt[id] = art }

    /// Puts `image` on one part of the record, or clears it with `nil`. Returns false if it couldn't be saved.
    @discardableResult
    func setArt(_ image: NSImage?, part: RecordPart, for id: String) -> Bool {
        var art = recordArt[id] ?? RecordArtStore.load(id)
        artLoaded.insert(id)
        if let image {
            guard let saved = RecordArtStore.save(image, id: id, part: part) else { return false }
            // A new picture starts centred at its natural size.
            art[part] = saved
            art[fit: part] = .identity
            RecordArtStore.saveFits(art, id: id)
        } else {
            RecordArtStore.remove(id, part: part)
            art[part] = nil
            art[fit: part] = .identity
            RecordArtStore.saveFits(art, id: id)
        }
        recordArt[id] = art
        return true
    }

    private var lyricsCache: [String: LyricsState] = [:]
    private var statusDate = Date()
    private var seekRequest = 0

    /// Set for snapshots, which must stay silent.
    var snapshot = false
    private var sounds: VinylSounds? { snapshot ? nil : .shared }

    var active = false {
        didSet { if !active { coverTask?.cancel() } }
    }

    let app: AppModel
    private var coverTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []
    /// The playlist the current record was started from; playback continues through it.
    private var queue: [Track] = []
    private var queuePlaylist: Playlist?
    private var lastStatus: NowPlaying?
    private var playRequest = 0

    init(app: AppModel) {
        self.app = app
        app.$nowPlaying.sink { [weak self] status in self?.statusChanged(status) }.store(in: &subscriptions)
        app.$artwork.sink { [weak self] image in self?.artworkChanged(image) }.store(in: &subscriptions)
    }

    func start() {
        statusChanged(app.nowPlaying)
        artworkChanged(app.artwork)
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            while !Task.isCancelled, let self, self.active, !(await self.loadPlaylists()) {
                try? await Task.sleep(for: Self.retryInterval)
            }
        }
    }

    private func loadPlaylists() async -> Bool {
        guard app.music.isRunning else {
            message = "Open Music to load your LPs"
            return false
        }
        do {
            playlists = try await app.music.run(MusicScripts.playlists)
            message = playlists.isEmpty ? "No playlists" : nil
            let saved = UserDefaults.standard.string(forKey: Defaults.lpPlaylist)
            if let first = playlists.first(where: { $0.id == saved }) ?? playlists.first { choose(first) }
            return true
        } catch {
            message = "Allow access to Music (System Settings > Privacy & Security > Automation)"
            return false
        }
    }

    func choose(_ next: Playlist) {
        playlist = next
        tracks = []
        message = nil
        UserDefaults.standard.set(next.id, forKey: Defaults.lpPlaylist)
        coverTask?.cancel()
        coverTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.app.music.run(try MusicScripts.tracks(inPlaylist: next.id))
                guard !Task.isCancelled else { return }
                // The same song can appear twice; records are identified by track id.
                var seen: Set<String> = []
                self.tracks = loaded.filter { seen.insert($0.id).inserted }
                if self.tracks.isEmpty { self.message = "This playlist is empty" }
            } catch {
                guard !Task.isCancelled else { return }
                self.message = "Couldn't load songs"
                return
            }
            for track in self.tracks where self.covers[track.id] == nil {
                guard !Task.isCancelled else { return }
                if let image = await self.cover(of: track.id, in: next.id) { self.covers[track.id] = image }
            }
        }
    }

    private func cover(of id: String, in playlistID: String) async -> NSImage? {
        if let cached = CoverCache.load(id) { return cached }
        guard let script = try? MusicScripts.artwork(track: id, inPlaylist: playlistID),
              let data = try? await app.music.run(script), let image = NSImage(data: data) else { return nil }
        return CoverCache.store(image, id: id)
    }

    // MARK: Playback

    func play(_ track: Track) {
        guard let playlist else { return }
        queue = tracks
        queuePlaylist = playlist
        history = []
        begin(track)
    }

    private func begin(_ track: Track, remember: Bool = true) {
        guard let list = queuePlaylist else { return }
        if remember, let current, current.id != track.id { history.append(current) }
        playRequest += 1
        let request = playRequest
        current = track
        currentCover = covers[track.id]
        loading = true
        scrub = nil
        seekRequest += 1
        armParked = false
        lyrics = .loading
        message = nil
        updateBackdrop()
        sounds?.needleUp()
        sounds?.startCrackle()
        Task {
            do {
                try await app.music.play(track: track.id, inPlaylist: list.id)
            } catch {
                if request == playRequest { message = "This song can't be played in Music" }
                log.error("LP play failed: \(String(describing: error), privacy: .public)")
            }
            guard request == playRequest else { return }
            sounds?.needleDown()
            sounds?.stopCrackle()
            lastStatus = nil
            // Status first, so the needle never sees a moment with no song and swings home.
            await app.refresh()
            if request == playRequest { loading = false }
        }
    }

    func step(_ offset: Int) {
        guard let current, let i = queue.firstIndex(where: { $0.id == current.id }) else {
            app.press(offset > 0 ? .next : .previous)
            return
        }
        if offset < 0, shuffle, let last = history.popLast() {
            begin(last, remember: false)
        } else if let next = neighbor(of: i, offset > 0 ? 1 : -1, finished: false) {
            begin(next)
        }
    }

    /// The record after (or before) queue index `i`, following shuffle and repeat.
    private func neighbor(of i: Int, _ direction: Int, finished: Bool) -> Track? {
        if finished, repeatMode == .one { return queue[i] }
        if shuffle, direction > 0, queue.count > 1 {
            let played = Set(history.map(\.id) + [queue[i].id])
            let fresh = queue.filter { !played.contains($0.id) }
            if let pick = fresh.randomElement() { return pick }
            // Every record has been played once.
            if repeatMode == .off, finished { return nil }
            history = []
            return queue.filter { $0.id != queue[i].id }.randomElement()
        }
        let j = i + direction
        if queue.indices.contains(j) { return queue[j] }
        return repeatMode == .off ? nil : queue[(j + queue.count) % queue.count]
    }

    func cycleRepeat() { repeatMode = repeatMode.next }

    func togglePlay() {
        app.press(.playPause)
    }

    /// Status of the record on the platter; `nil` while Music still reports another one.
    var playing: NowPlaying? {
        guard !loading, let status = app.nowPlaying, status.trackID != nil,
              status.trackID == current?.id, status.duration > 0 else { return nil }
        return status
    }

    /// Music is polled once a second; this fills in between.
    var estimatedPosition: Double {
        if let scrub { return scrub }
        guard let status = playing else { return 0 }
        let passed = status.state == .playing ? Date().timeIntervalSince(statusDate) : 0
        return min(status.position + passed, status.duration)
    }

    /// Jumps within the current record; `resume` also starts it when paused.
    func seek(to seconds: Double, resume: Bool = false) {
        guard let status = playing else {
            scrub = nil
            return
        }
        let target = min(max(seconds, 0), max(status.duration - 1, 0))
        scrub = target
        seekRequest += 1
        let request = seekRequest
        Task {
            do {
                try await app.music.run(MusicScripts.seek(to: target))
                if resume { sounds?.needleDown() }
                if resume, status.state != .playing { try await app.music.run(MusicScripts.playPause) }
            } catch {
                log.error("LP seek failed: \(String(describing: error), privacy: .public)")
            }
            await app.refresh()
            // A newer drag owns the needle.
            if request == seekRequest { scrub = nil }
        }
    }

    /// Takes the needle off: the music stops until it is put back.
    func liftNeedle() {
        scrub = nil
        armParked = true
        sounds?.needleUp()
        if app.nowPlaying?.state == .playing { togglePlay() }
    }

    func beginScrub(_ seconds: Double) {
        seekRequest += 1
        scrub = seconds
    }

    func loadLyrics() async {
        guard lyricsOn, let status = playing, let id = status.trackID else {
            if current == nil { lyrics = .idle }
            return
        }
        if let cached = lyricsCache[id] {
            lyrics = cached
            return
        }
        if MusicID.isValid(id), let stored = LyricsStore.load(id) {
            lyrics = .found(stored)
            return
        }
        lyrics = .loading
        var result: LyricsState
        do {
            let found = try await LyricsService.find(title: status.title, artist: status.artist, duration: status.duration)
            result = found.map(LyricsState.found) ?? .missing
            if let found, MusicID.isValid(id) { try? LyricsStore.save(found, id: id) }
        } catch {
            result = .failed
        }
        guard !Task.isCancelled, playing?.trackID == id else { return }
        if case .found = result {} else if let own = try? await app.music.run(MusicScripts.lyrics), !own.isEmpty {
            result = .found(Lyrics(lines: LyricsService.read(own.replacingOccurrences(of: "\r", with: "\n")), origin: .embedded))
        }
        guard !Task.isCancelled, playing?.trackID == id else { return }
        if result != .failed { lyricsCache[id] = result }
        lyrics = result
    }

    func toggleLyrics() {
        withAnimation(.spring(duration: 0.55)) { lyricsOn.toggle() }
    }

    /// For snapshots only.
    func preview(_ lines: [LyricLine]) { lyrics = .found(Lyrics(lines: lines, origin: .exact)) }

    /// Opens the lyrics editor window.
    var editLyrics: (() -> Void)?
    /// Opens the window for picking lyrics from search results.
    var findLyrics: (() -> Void)?

    /// Saves the user's own lyrics; they win over downloaded ones.
    func saveLyrics(_ lines: [LyricLine], id: String) throws {
        let own = Lyrics(lines: lines, origin: .own)
        try LyricsStore.save(own, id: id)
        lyricsCache[id] = nil
        if current?.id == id { lyrics = .found(own) }
    }

    func removeOwnLyrics(id: String) throws {
        try LyricsStore.removeOwn(id)
        lyricsCache[id] = nil
        if current?.id == id { Task { await loadLyrics() } }
    }

    private func statusChanged(_ status: NowPlaying?) {
        statusDate = Date()
        if status?.state == .playing, status?.state != lastStatus?.state { armParked = false }
        guard active, !loading else { return }
        defer { lastStatus = status }
        if finished(status), let current, let i = queue.firstIndex(where: { $0.id == current.id }),
           current.id == lastStatus?.trackID {
            if let next = neighbor(of: i, 1, finished: true) {
                // Not from inside the publisher's own update.
                Task { self.begin(next) }
            }
            return
        }
        guard let status, let id = status.trackID, id != current?.id else { return }
        current = Track(id: id, title: status.title, artist: status.artist)
        currentCover = covers[id] ?? CoverCache.load(id)
        updateBackdrop()
    }

    private func finished(_ status: NowPlaying?) -> Bool {
        guard let last = lastStatus, last.state == .playing, last.duration > 0,
              last.position >= last.duration - Self.endWindow, let status else { return false }
        return status.trackID != last.trackID || status.state == .stopped
            || (status.state == .paused && status.position < 1)
    }

    private func artworkChanged(_ image: NSImage?) {
        // AppModel publishes artwork after the matching status, so it belongs to that status' track.
        guard active, !loading, let image, let id = app.nowPlaying?.trackID, id == current?.id else { return }
        let small = CoverCache.store(image, id: id)
        covers[id] = small
        currentCover = small
        updateBackdrop()
    }

    private func updateBackdrop() {
        backdrop = currentCover.flatMap { CoverCache.blurred($0) }
    }
}

/// Small covers on disk, so a playlist shows its art at once the next time.
enum CoverCache {
    private static let side = 480
    private static let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.lpdeck/covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func load(_ id: String) -> NSImage? {
        guard MusicID.isValid(id) else { return nil }
        return NSImage(contentsOf: folder.appendingPathComponent("\(id).jpg"))
    }

    @discardableResult
    static func store(_ image: NSImage, id: String) -> NSImage {
        guard let small = resized(image, to: side) else { return image }
        if MusicID.isValid(id),
           let data = small.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
            try? data.write(to: folder.appendingPathComponent("\(id).jpg"))
        }
        let result = NSImage(size: NSSize(width: side, height: side))
        result.addRepresentation(small)
        return result
    }

    /// A still, heavily blurred copy; cheaper than a live blur over the whole screen.
    static func blurred(_ image: NSImage) -> NSImage? {
        guard let small = resized(image, to: 96), let input = CIImage(bitmapImageRep: small) else { return nil }
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: 18)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25])
            .cropped(to: input.extent)
        guard let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 96, height: 96))
    }

    /// Centre-cropped square bitmap.
    private static func resized(_ image: NSImage, to side: Int) -> NSBitmapImageRep? {
        guard image.size.width > 0, image.size.height > 0, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let edge = min(image.size.width, image.size.height)
        let source = NSRect(x: (image.size.width - edge) / 2, y: (image.size.height - edge) / 2, width: edge, height: edge)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: source, operation: .copy, fraction: 1)
        return rep
    }
}
