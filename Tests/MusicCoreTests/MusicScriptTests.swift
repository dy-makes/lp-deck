import Foundation
import Testing
@testable import MusicCore

@Test func readsAPlayingSong() throws {
    let reply = ScriptValue.list([.text("playing"), .text("0A1B"), .text("Song"), .text("Band"), .number(12.5), .number(200)])
    let now = try MusicScripts.status.decode(reply)
    #expect(now == NowPlaying(state: .playing, trackID: "0A1B", title: "Song", artist: "Band", position: 12.5, duration: 200))
}

@Test func readsAnEmptyPlayer() throws {
    let now = try MusicScripts.status.decode(.list([.text("stopped")]))
    #expect(now.trackID == nil && now.state == .stopped)
}

@Test func fastForwardingCountsAsPlaying() throws {
    #expect(try MusicScripts.status.decode(.list([.text("fast forwarding")])).state == .playing)
}

@Test func readsCommaDecimals() throws {
    let reply = ScriptValue.list([.text("paused"), .text("AB"), .text("A"), .missing, .text("3,5"), .number(9)])
    let now = try MusicScripts.status.decode(reply)
    #expect(now.position == 3.5 && now.artist == "")
}

@Test func readsTrackColumnsIntoRows() throws {
    let reply = ScriptValue.list([
        .list([.text("A1"), .text("B2")]),
        .list([.text("One"), .text("Two")]),
        .list([.missing, .text("Band")]),
    ])
    let tracks = try MusicScripts.tracks(inPlaylist: "FF").decode(reply)
    #expect(tracks == [Track(id: "A1", title: "One", artist: ""), Track(id: "B2", title: "Two", artist: "Band")])
}

@Test func readsNoPlaylists() throws {
    #expect(try MusicScripts.playlists.decode(.list([.list([]), .list([])])).isEmpty)
}

@Test func rejectsUnevenColumns() {
    #expect(throws: ScriptDecodeError.self) {
        try MusicScripts.playlists.decode(.list([.list([.text("A1"), .text("B2")]), .list([.text("Only")])]))
    }
}

@Test func keepsScriptsFreeOfInjectedText() {
    #expect(!MusicID.isValid(#"1" & quit"#))
    #expect(throws: ScriptDecodeError.self) { try MusicScripts.play(track: #"1" & quit"#, inPlaylist: "CD") }
    #expect(throws: ScriptDecodeError.self) { try MusicScripts.tracks(inPlaylist: "") }
}

@Test func seeksWithDotDecimals() {
    #expect(MusicScripts.seek(to: 12.5).source.contains("to 12.50"))
    #expect(MusicScripts.seek(to: -3).source.contains("to 0.00"))
}

@Test func noArtworkIsNil() throws {
    #expect(try MusicScripts.artwork.decode(.missing) == nil)
    #expect(try MusicScripts.artwork.decode(.data(Data([1, 2]))) == Data([1, 2]))
}

@Test func repeatCycles() {
    #expect(RepeatMode.off.next == .one && RepeatMode.one.next == .all && RepeatMode.all.next == .off)
}
