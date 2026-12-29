import Foundation

/// Uses the contour in image pixels, so camera aspect ratio and head roll don't
/// affect the measurement. Vision supplies the eyelid points in contour order.
enum Eyelid {
    static func aperture(_ points: [CGPoint]) -> Double? {
        guard points.count >= 4, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        var spanSquared: CGFloat = 0
        var twiceArea: CGFloat = 0
        for (i, p) in points.enumerated() {
            let q = points[(i + 1) % points.count]
            twiceArea += p.x * q.y - p.y * q.x
            for other in points.dropFirst(i + 1) {
                let x = p.x - other.x
                let y = p.y - other.y
                spanSquared = max(spanSquared, x * x + y * y)
            }
        }
        guard spanSquared >= 10 * 10 else { return nil }
        let value = abs(twiceArea) / (2 * spanSquared)
        return value.isFinite && value < 0.65 ? Double(value) : nil
    }
}

/// A blink is a gesture, never proof of identity.
struct BlinkDetector {
    enum Phase { case acquiring, ready, closed, complete }
    struct Eyes {
        let left: Double
        let right: Double
    }

    private(set) var phase: Phase = .acquiring
    private var samples = [Eyes]()
    private var reference = Eyes(left: 0, right: 0)
    private var lastTime: Double?
    private var started: Double?
    private var closure: Double = 0
    private var evidence = 0
    private var strong = false
    private var recovered = 0

    mutating func reset() { self = Self() }

    // A brief loss of landmarks during eyelid closure must not count as a
    // blink or erase the open-eye baseline. A longer interruption starts over.
    mutating func missing(at time: Double) {
        guard let lastTime, time.isFinite, time >= lastTime, time - lastTime < 0.23 else {
            reset()
            return
        }
        recovered = 0
    }

    // A blink may briefly erase the eye contours even though the same face
    // remains visible. In this case only a bilateral reading from Core Image
    // can start the closure. Reopening still requires both Vision contours.
    mutating func withoutContours(bilateralClosure: Bool?, at time: Double) {
        guard bilateralClosure == true, phase == .ready || phase == .closed,
            let lastTime, time > lastTime, time - lastTime < 0.23
        else {
            missing(at: time)
            return
        }
        observe(Eyes(left: 0, right: 0), bilateralClosure: true, at: time)
    }

    // A Core Image-only session has binary classification for both eyes.
    // Normalize it to a fixed scale and keep the same timing and rearm rules.
    mutating func classified(closed: Bool, at time: Double) {
        let value = closed ? 0.0 : 0.2
        observe(Eyes(left: value, right: value), bilateralClosure: closed, at: time)
    }

    mutating func observe(_ eyes: Eyes, bilateralClosure: Bool?, at time: Double) {
        guard phase != .complete else { return }
        guard time.isFinite, eyes.left.isFinite, eyes.right.isFinite,
            (0...0.65).contains(eyes.left), (0...0.65).contains(eyes.right)
        else {
            reset()
            return
        }
        if let lastTime, time <= lastTime || time - lastTime >= 0.23 { reset() }
        lastTime = time
        if phase == .acquiring {
            guard min(eyes.left, eyes.right) > 0.035, bilateralClosure != true else { return }
            if started == nil { started = time }
            samples.append(eyes)
            if samples.count > 24 { samples.removeFirst() }
            guard samples.count >= 6, time - (started ?? time) >= 0.24 else { return }
            let index = (samples.count - 1) * 3 / 4
            reference = Eyes(
                left: samples.map(\.left).sorted()[index],
                right: samples.map(\.right).sorted()[index])
            samples.removeAll()
            phase = .ready
            return
        }

        let l = eyes.left / reference.left
        let r = eyes.right / reference.right
        let avg = (l + r) / 2
        let both = max(l, r)
        let open = min(l, r) >= 0.76 && avg >= 0.83 && bilateralClosure != true
        // Core Image supplies a second signal when Vision smooths the contour.
        let corroborated = bilateralClosure == true && both < 1.08 && avg < 0.95
        let closed = (both < 0.82 && avg < 0.70) || corroborated
        if phase == .ready {
            guard closed else {
                if open {
                    func adapt(_ base: Double, _ value: Double) -> Double {
                        base + (value > base ? 0.10 : 0.018) * (min(value, base * 1.25) - base)
                    }
                    reference = Eyes(
                        left: adapt(reference.left, eyes.left), right: adapt(reference.right, eyes.right))
                }
                return
            }
            phase = .closed
            closure = time
            evidence = 0
            strong = false
            recovered = 0
        }
        guard time - closure <= 1.25 else {
            reset()
            return
        }
        if closed {
            evidence += 1
            strong = strong || corroborated || (avg < 0.49 && both < 0.65)
            recovered = 0
        } else if open {
            if evidence < 2 && !strong {
                phase = .ready
                return
            }
            recovered += 1
            if recovered >= 2 && time - closure >= 0.045 { phase = .complete }
        } else {
            recovered = 0
        }
    }
}
