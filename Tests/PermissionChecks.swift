import Foundation

@main enum PermissionChecks {
    static func main() {
        var flow = PermissionFlow()
        let first = UUID(), second = UUID()
        precondition(!flow.pending)
        precondition(flow.begin(.accessibility, id: first, now: 5))
        precondition(!flow.begin(.accessibility, id: second, now: 5.1))
        precondition(!flow.begin(.dialog, id: second, now: 5.2))
        // A timer tick before Settings activates cannot count as a denial.
        precondition(flow.poll(granted: false, active: true, now: 6) == .waiting)
        flow.resign()
        precondition(flow.poll(granted: false, active: false, now: 15) == .waiting)
        precondition(flow.poll(granted: true, active: false, now: 18) == .granted)
        precondition(flow.finish(first))
        precondition(!flow.finish(first) && !flow.pending)

        // Neither losing focus nor an unrelated AX grant resolves Touch ID.
        precondition(flow.begin(.dialog, id: second, now: 20))
        flow.resign()
        precondition(flow.poll(granted: true, active: true, now: 21) == .waiting)
        precondition(flow.poll(granted: false, active: false, now: 200) == .waiting)
        precondition(!flow.finish(first) && flow.id == second)
        precondition(flow.finish(second))

        for kind in [PermissionFlow.Request.cameraSettings, .accessibility] {
            let id = UUID()
            precondition(flow.begin(kind, id: id, now: 210))
            flow.resign()
            precondition(flow.poll(granted: false, active: true, now: 213) == .returned)
            precondition(flow.finish(id))
            let retry = UUID()
            precondition(flow.begin(kind, id: retry, now: 215))
            precondition(!flow.finish(id))
            precondition(flow.poll(granted: false, active: true, now: 216) == .waiting)
            precondition(flow.poll(granted: false, active: false, now: 335) == .expired)
            precondition(flow.finish(retry))
        }
        print("Permission checks passed")
    }
}
