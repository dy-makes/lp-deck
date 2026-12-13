import Foundation

/// A piece of AppleScript for Music together with the code that reads its reply.
public struct MusicScript<Output>: Sendable {
    public let source: String
    private let read: @Sendable (ScriptValue) throws -> Output

    init(_ source: String, read: @escaping @Sendable (ScriptValue) throws -> Output) {
        self.source = source
        self.read = read
    }

    public func decode(_ reply: ScriptValue) throws -> Output {
        try read(reply)
    }
}

extension MusicScript where Output == Void {
    init(_ source: String) {
        self.init(source) { _ in }
    }
}

/// Persistent IDs are pasted into script source, so only plain hex is let through.
public enum MusicID {
    public static func isValid(_ id: String) -> Bool {
        (1...32).contains(id.count) && id.allSatisfy(\.isHexDigit)
    }

    static func checked(_ id: String) throws -> String {
        guard isValid(id) else { throw ScriptDecodeError.unexpected("not a persistent ID: \(id)") }
        return id
    }
}

public enum MusicScripts {
    private static func tell(_ body: String) -> String {
        "tell application \"Music\"\n\(body)\nend tell"
    }

    private static func playlist(_ id: String) throws -> String {
        "(first user playlist whose persistent ID is \"\(try MusicID.checked(id))\")"
    }

    /// State, and for a loaded song its id, name, artist, position and length.
    public static let status = MusicScript<NowPlaying>(tell("""
        set s to player state as text
        try
            set t to current track
            return {s, persistent ID of t, name of t, artist of t, player position, duration of t}
        on error
            return {s}
        end try
        """)) { reply in
        guard let fields = reply.items, let state = fields.first?.text else {
            throw ScriptDecodeError.unexpected("status")
        }
        guard fields.count == 6 else { return NowPlaying(state: PlayerState(reported: state)) }
        let id = fields[1].text ?? ""
        return NowPlaying(
            state: PlayerState(reported: state),
            trackID: id.isEmpty ? nil : id,
            title: fields[2].text ?? "",
            artist: fields[3].text ?? "",
            position: fields[4].number ?? 0,
            duration: fields[5].number ?? 0
        )
    }

    /// The user's own playlists, without folders and built-in lists.
    public static let playlists = MusicScript<[Playlist]>(tell("""
        return {persistent ID of every user playlist whose special kind is none, name of every user playlist whose special kind is none}
        """)) { reply in
        try zip(reply, 2) { Playlist(id: $0[0], name: $0[1]) }
    }

    public static func tracks(inPlaylist id: String) throws -> MusicScript<[Track]> {
        let list = try playlist(id)
        return MusicScript(tell("""
            set p to \(list)
            return {persistent ID of every track of p, name of every track of p, artist of every track of p}
            """)) { reply in
            try zip(reply, 3) { Track(id: $0[0], title: $0[1], artist: $0[2]) }
        }
    }

    /// Starts one song of a playlist. Music then stops after it, so the app picks what comes next.
    public static func play(track id: String, inPlaylist playlistID: String) throws -> MusicScript<Void> {
        let track = try MusicID.checked(id)
        let list = try playlist(playlistID)
        return MusicScript(tell("play (first track of \(list) whose persistent ID is \"\(track)\")"))
    }

    /// Only the persistent ID of the loaded song, for checking a play request landed.
    public static let currentTrackID = MusicScript<String?>(tell("""
        try
            return {player state as text, persistent ID of current track}
        on error
            return {player state as text}
        end try
        """)) { reply in
        guard let fields = reply.items, fields.count == 2, fields[0].text == "playing" else { return nil }
        return fields[1].text
    }

    public static let playPause = MusicScript<Void>(tell("playpause"))
    public static let next = MusicScript<Void>(tell("next track"))
    /// Back to the start of the song, or to the one before when already near the start.
    public static let previous = MusicScript<Void>(tell("back track"))

    public static func seek(to seconds: Double) -> MusicScript<Void> {
        let value = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), max(0, seconds))
        return MusicScript(tell("set player position to \(value)"))
    }

    /// Cover of the loaded song, or nil when it has none.
    public static let artwork = MusicScript<Data?>(tell("""
        try
            return raw data of artwork 1 of current track
        on error
            return missing value
        end try
        """), read: picture)

    /// Cover of a playlist song, or nil when it has none.
    public static func artwork(track id: String, inPlaylist playlistID: String) throws -> MusicScript<Data?> {
        let track = try MusicID.checked(id)
        let list = try playlist(playlistID)
        return MusicScript(tell("""
            try
                return raw data of artwork 1 of (first track of \(list) whose persistent ID is "\(track)")
            on error
                return missing value
            end try
            """), read: picture)
    }

    /// Lyrics saved in the loaded song; empty for most streamed songs.
    public static let lyrics = MusicScript<String>(tell("""
        try
            return lyrics of current track
        on error
            return ""
        end try
        """)) { $0.text ?? "" }

    @Sendable private static func picture(_ reply: ScriptValue) -> Data? {
        if case .data(let bytes) = reply, !bytes.isEmpty { return bytes }
        return nil
    }

    /// Reads a list of equally long lists, one per property, into rows.
    private static func zip<Row>(_ reply: ScriptValue, _ width: Int, row: ([String]) -> Row) throws -> [Row] {
        guard let columns = reply.items?.map({ $0.items ?? [] }), columns.count == width else {
            throw ScriptDecodeError.unexpected("expected \(width) lists")
        }
        let height = columns[0].count
        guard columns.allSatisfy({ $0.count == height }) else {
            throw ScriptDecodeError.unexpected("lists of different lengths")
        }
        return (0..<height).map { i in row(columns.map { $0[i].text ?? "" }) }
    }
}
