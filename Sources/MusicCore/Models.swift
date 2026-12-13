import Foundation

/// What the Music player is doing.
public enum PlayerState: String, Sendable {
    case playing, paused, stopped

    /// Music also reports "fast forwarding" and "rewinding"; both count as playing.
    init(reported: String) {
        self = PlayerState(rawValue: reported) ?? (reported.isEmpty ? .stopped : .playing)
    }
}

/// The deck's own repeat setting: Off, then One, then All.
public enum RepeatMode: String, Sendable, CaseIterable {
    case off, one, all

    public var next: RepeatMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// One reading of the player.
public struct NowPlaying: Equatable, Sendable {
    public var state: PlayerState
    /// Persistent ID of the loaded song; nil when nothing is loaded.
    public var trackID: String?
    public var title: String
    public var artist: String
    public var position: Double
    public var duration: Double

    public init(state: PlayerState, trackID: String? = nil, title: String = "", artist: String = "",
                position: Double = 0, duration: Double = 0) {
        self.state = state
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.position = position
        self.duration = duration
    }
}

public struct Track: Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String

    public init(id: String, title: String, artist: String) {
        self.id = id
        self.title = title
        self.artist = artist
    }
}

public struct Playlist: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
