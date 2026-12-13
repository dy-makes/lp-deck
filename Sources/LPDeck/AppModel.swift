import AppKit
import MusicCore

/// Keeps an up-to-date reading of Music (checked every second) and the cover of what is loaded.
@MainActor
final class AppModel: ObservableObject {
    enum Transport { case previous, next, playPause }

    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var notice: String?

    let music = MusicBridge()
    private var ticker: Task<Void, Never>?
    private var coverFor: String?

    /// For snapshots only.
    func previewStatus(_ status: NowPlaying) { nowPlaying = status }

    func start() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func refresh() async {
        guard music.isRunning else {
            nowPlaying = nil
            artwork = nil
            coverFor = nil
            notice = "Music not running"
            return
        }
        do {
            let reading = try await music.run(MusicScripts.status)
            nowPlaying = reading
            notice = nil
            guard reading.trackID != coverFor else { return }
            coverFor = reading.trackID
            let bytes = reading.trackID == nil ? nil : try await music.run(MusicScripts.artwork)
            artwork = bytes.flatMap(NSImage.init(data:))
        } catch {
            show(error)
        }
    }

    func press(_ button: Transport) {
        let script: MusicScript<Void> = switch button {
        case .previous: MusicScripts.previous
        case .next: MusicScripts.next
        case .playPause: MusicScripts.playPause
        }
        Task {
            do { try await music.run(script) } catch { show(error) }
            await refresh()
        }
    }

    private func show(_ error: Error) {
        switch error {
        case MusicError.notAllowed:
            notice = "Allow Music in Settings > Privacy > Automation"
        case MusicError.failed(let code, _):
            notice = "Music error \(code)"
        default:
            notice = "Unexpected response"
        }
        log.error("Music: \(String(describing: error), privacy: .public)")
    }
}
