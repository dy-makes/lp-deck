import os

/// UserDefaults keys.
enum Defaults {
    static let lpLyrics = "lpLyrics"
    static let lpPlaylist = "lpPlaylist"
    static let lpSounds = "lpSounds"
    static let lpShuffle = "lpShuffle"
    static let lpFinish = "lpFinish"
    static let lpRepeat = "lpRepeat"
    static let lpShelf = "lpShelf"
    static let lpHidden = "lpHidden"
}

let log = Logger(subsystem: "local.lpdeck", category: "app")
