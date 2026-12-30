import Foundation

/// A visit to System Settings has no completion handler. In-process dialogs
/// (owner authentication and camera consent) always require their own callback.
struct PermissionFlow {
    enum Request: Equatable { case accessibility, cameraSettings, dialog }
    enum Result: Equatable { case waiting, granted, returned, expired }
    private(set) var id: UUID?
    private(set) var request: Request?
    private var deadline: TimeInterval = 0
    private var leftApp = false
    var pending: Bool { id != nil }
    var external: Bool { request == .accessibility || request == .cameraSettings }

    mutating func begin(_ kind: Request, id: UUID, now: TimeInterval) -> Bool {
        guard !pending else { return false }
        self.id = id
        request = kind
        deadline = now + 120
        leftApp = false
        return true
    }

    mutating func resign() {
        if external { leftApp = true }
    }

    func poll(granted: Bool, active: Bool, now: TimeInterval) -> Result {
        guard external else { return .waiting }
        guard now < deadline else { return .expired }
        if granted { return .granted }
        return leftApp && active ? .returned : .waiting
    }

    mutating func finish(_ id: UUID) -> Bool {
        guard self.id == id else { return false }
        self = PermissionFlow()
        return true
    }
}
