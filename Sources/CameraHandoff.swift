import Foundation

/// One permission callback can start at most one capture, in the same window.
/// Automatic handoff is brief. If macOS kept focus, wait for a deliberate click
/// instead of dropping a successful owner confirmation or starting much later.
struct CameraHandoff {
    enum Decision: Equatable { case idle, wait, resume, start, expired }
    static let autoInterval = 3.0
    static let validity = 45.0
    private let id: UUID
    private let deadline: TimeInterval
    private var automaticUntil: TimeInterval
    private var finished = false

    init(id: UUID, now: TimeInterval) {
        self.id = id
        deadline = now + Self.validity
        automaticUntil = now + Self.autoInterval
    }

    mutating func update(id: UUID, now: TimeInterval, focused: Bool, clicked: Bool = false) -> Decision {
        guard id == self.id, !finished else { return .idle }
        guard now.isFinite, now < deadline else {
            finished = true
            return .expired
        }
        if clicked { automaticUntil = now + Self.autoInterval }
        if now >= automaticUntil { return .resume }
        guard focused else { return .wait }
        finished = true
        return .start
    }
}
