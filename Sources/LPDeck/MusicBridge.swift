import AppKit
import MusicCore

enum MusicError: Error {
    /// The user has not allowed LP Deck to control Music.
    case notAllowed
    case failed(code: Int, message: String)
    /// A play request went through but the song never started.
    case didNotStart
}

/// Sends scripts to Music one at a time. NSAppleScript must not run on two threads at once,
/// so every script goes through one serial queue.
final class MusicBridge: @unchecked Sendable {
    private let lane = DispatchQueue(label: "lpdeck.music")

    /// Any script that names Music would open it, so callers look first.
    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" }
    }

    func run<Output>(_ script: MusicScript<Output>) async throws -> Output {
        let reply: ScriptValue = try await withCheckedThrowingContinuation { done in
            lane.async {
                var error: NSDictionary?
                guard let result = NSAppleScript(source: script.source)?.executeAndReturnError(&error), error == nil else {
                    let code = error?[NSAppleScript.errorNumber] as? Int ?? 0
                    let message = error?[NSAppleScript.errorMessage] as? String ?? ""
                    // -1743: the Automation permission was refused.
                    done.resume(throwing: code == -1743 ? MusicError.notAllowed : MusicError.failed(code: code, message: message))
                    return
                }
                done.resume(returning: ScriptValue(result))
            }
        }
        return try script.decode(reply)
    }

    /// Plays a playlist song and waits up to four seconds for Music to report it.
    func play(track id: String, inPlaylist playlistID: String) async throws {
        try await run(try MusicScripts.play(track: id, inPlaylist: playlistID))
        for _ in 0..<20 {
            if try await run(MusicScripts.currentTrackID) == id { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw MusicError.didNotStart
    }
}

extension ScriptValue {
    init(_ reply: NSAppleEventDescriptor) {
        switch reply.descriptorType {
        case typeAEList:
            self = .list(reply.numberOfItems == 0 ? [] : (1...reply.numberOfItems).map {
                reply.atIndex($0).map(ScriptValue.init) ?? .missing
            })
        case typeSInt16, typeSInt32, typeSInt64, typeUInt32, typeIEEE32BitFloatingPoint, typeIEEE64BitFloatingPoint:
            self = .number(reply.doubleValue)
        case typeUnicodeText, typeUTF8Text, typeChar:
            self = .text(reply.stringValue ?? "")
        case typeType where reply.typeCodeValue == 0x6D73_6E67, typeNull:  // 'msng' is missing value
            self = .missing
        default:
            self = .data(reply.data)
        }
    }
}
