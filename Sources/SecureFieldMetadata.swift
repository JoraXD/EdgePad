import Foundation

// A single-line secure field can report its length either directly or via
// its full line range. Never treat missing data as an empty password.
struct SecureFieldMetadata {
    static func count(direct: Int?, line: CFRange?, selection: CFRange?, extraLine: Bool) -> Int? {
        if let direct { return direct >= 0 ? direct : nil }
        guard !extraLine, let line, line.location == 0, line.length >= 0,
              line.length != kCFNotFound, let selection,
              selection.location >= 0, selection.location <= line.length,
              selection.length >= 0, selection.length <= line.length - selection.location
        else { return nil }
        return line.length
    }
}

// Unknown metadata is not an empty field. The compatibility path relies on
// a separately authorized and continuously checked lock-cycle input history.
enum SecureFieldCount: Equatable {
    case known(Int), unavailable, invalid
}

enum SecureFieldVerification: Equatable {
    case counted, inputHistory

    static func initial(_ count: SecureFieldCount, compatibility: Bool) -> Self? {
        switch count {
        case .known(0): return .counted
        case .unavailable where compatibility: return .inputHistory
        default: return nil
        }
    }

    func allows(_ count: SecureFieldCount, expected: Int, compatibility: Bool) -> Bool {
        // If a real count is available even in compatibility mode, enforce it.
        if self == .inputHistory && !compatibility { return false }
        switch count {
        case .known(let actual): return actual == expected
        case .unavailable: return self == .inputHistory && compatibility
        case .invalid: return false
        }
    }
}
