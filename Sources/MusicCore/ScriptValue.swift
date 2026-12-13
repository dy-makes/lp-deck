import Foundation

/// An AppleScript result, reduced to the shapes LP Deck reads.
/// The app converts the raw Apple event reply into this, so decoding can be tested without Music.
public indirect enum ScriptValue: Equatable, Sendable {
    case text(String)
    case number(Double)
    case data(Data)
    case list([ScriptValue])
    case missing

    var text: String? {
        switch self {
        case .text(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        case .missing: return ""
        default: return nil
        }
    }

    var number: Double? {
        switch self {
        case .number(let n): return n
        // Some locales hand reals back as text with a decimal comma.
        case .text(let s): return Double(s.replacingOccurrences(of: ",", with: "."))
        default: return nil
        }
    }

    var items: [ScriptValue]? {
        if case .list(let items) = self { return items }
        return nil
    }
}

public enum ScriptDecodeError: Error, Equatable {
    /// The reply did not have the shape the script promises.
    case unexpected(String)
}
