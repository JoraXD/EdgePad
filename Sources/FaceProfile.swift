import Foundation

/// A single, normalized numeric descriptor. No frames, names, or passwords.
struct FaceProfile: Equatable {
    // Distinct namespace from Vision request revisions. The pinned LUT reaches
    // the "certain" probability (0.9505) at its first qualifying bin, 0.52.
    static let adaRevision: UInt64 = 0x4144414600010001
    static let adaFloor: Float = 0.52
    var isAdaFace: Bool { revision == Self.adaRevision }
    let revision: UInt64
    let vector: [Float]

    init?(revision: UInt64, values: [Float]) {
        guard revision > 0, revision != Self.adaRevision || values.count == 512, (64...4096).contains(values.count),
            values.allSatisfy({ $0.isFinite })
        else { return nil }
        let length = sqrt(values.reduce(Float.zero) { $0 + $1 * $1 })
        guard length.isFinite && length > 1e-6 else { return nil }
        self.revision = revision
        vector = values.map { $0 / length }
    }

    var data: Data {
        var header = revision.littleEndian
        var output = withUnsafeBytes(of: &header) { Data($0) }
        vector.withUnsafeBytes { output.append(contentsOf: $0) }
        return output
    }
    init?(data: Data) {
        guard (264...16392).contains(data.count), data.count.isMultiple(of: 4) else { return nil }
        let header = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        let values = data.withUnsafeBytes { raw in
            stride(from: 8, to: data.count, by: 4).map { raw.loadUnaligned(fromByteOffset: $0, as: Float.self) }
        }
        self.init(revision: UInt64(littleEndian: header), values: values)
    }
    func similarity(_ sample: FaceProfile) -> Float? {
        guard sample.revision == revision && sample.vector.count == vector.count else { return nil }
        return zip(vector, sample.vector).reduce(Float.zero) { $0 + $1.0 * $1.1 }
    }
    func resembles(_ sample: FaceProfile) -> Bool {
        guard let cosine = similarity(sample) else { return false }
        return cosine >= (isAdaFace ? Self.adaFloor : 0.77)
    }
    static func combine(_ samples: [FaceProfile]) -> FaceProfile? {
        guard let first = samples.first, samples.count >= 3, samples.allSatisfy(first.resembles)
        else { return nil }
        var values = first.vector
        for other in samples.dropFirst() {
            for index in values.indices { values[index] += other.vector[index] }
        }
        return FaceProfile(revision: first.revision, values: values)
    }
}

/// Each attempt requires a centred face and two actions in random order.
/// A directed turn must be held briefly and followed by a return to centre.
/// The descriptor is sampled before and after the movements. Screen-lock
/// attempts instead collect a passive quorum without a movement prompt.
struct FaceSequence {
    enum Direction: CaseIterable { case left, right }
    enum Phase: Equatable {
        case start, blink
        case turn(Direction)
        case recenter, finish, complete, rejected
    }
    enum Rejection: String { case referenceMismatch, sampleContinuity, trackingInterrupted }
    private(set) var phase: Phase = .start
    private(set) var rejection: Rejection?
    // Initial unstable or mismatching candidates never become evidence. A
    // small, bounded acquisition window lets the camera settle without
    // lowering the identity threshold or allowing another unlock attempt.
    private(set) var initialMisses = 0
    private(set) var samples: [FaceProfile] = []
    private(set) var direction: Direction
    private(set) var blinkFirst: Bool
    private let reference: FaceProfile?
    private(set) var lockAttempt = false
    init?(unlock reference: FaceProfile) {
        guard reference.isAdaFace else { return nil }
        self.init(reference: reference, blinkFirst: true)
        lockAttempt = true
    }
    var usesRecognizeMe: Bool { reference?.isAdaFace ?? true }
    private var lastTime: Double?
    private var lastSample = -Double.infinity
    private var holdStart: Double?
    private var streak = 0

    init(
        reference: FaceProfile?, direction: Direction = Bool.random() ? .left : .right,
        blinkFirst: Bool = .random()
    ) {
        self.reference = reference
        self.direction = direction
        self.blinkFirst = blinkFirst
    }

    private(set) var reacquired = false
    private(set) var retriedLiveness = false

    // Keep the mismatch and tracking budgets, original scan deadline and
    // sampling interval. A retry never reuses any of the four observations.
    mutating func retryLiveness() -> Bool {
        guard lockAttempt, phase == .complete, !retriedLiveness, rejection == nil else { return false }
        retriedLiveness = true
        samples.removeAll()
        phase = .start
        return true
    }

    // A short detector dropout may restart acquisition once. Keep the
    // original mismatch budget and never reuse partial identity evidence.
    mutating func restartTracking() -> Bool {
        guard lockAttempt, !reacquired, !samples.isEmpty,
              phase == .start || phase == .finish, rejection == nil else { return false }
        reacquired = true
        samples.removeAll()
        lastTime = nil
        lastSample = -.infinity
        phase = .start
        return true
    }

    mutating func interrupt() {
        if lockAttempt {
            if !samples.isEmpty { rejection = .trackingInterrupted; phase = .rejected } else { lastTime = nil }
            return
        }
        self = FaceSequence(reference: reference)
    }

    mutating func observe(yaw: Double, at time: Double, blinked: Bool, sample: () -> FaceProfile?) {
        guard phase != .complete, phase != .rejected else { return }
        guard yaw.isFinite && time.isFinite else {
            interrupt()
            return
        }
        if let lastTime, time <= lastTime || time - lastTime > 0.45 {
            interrupt()
            return
        }
        lastTime = time
        let front = abs(yaw) <= 0.15
        switch phase {
        case .start, .finish:
            let interval = lockAttempt && samples.isEmpty ? 0.20 : 0.13
            guard front, time - lastSample > interval else { return }
            guard let value = sample() else { return }
            lastSample = time
            if let original = reference, !original.resembles(value) ||
                (lockAttempt && (original.similarity(value) ?? 0) < 0.60) {
                if lockAttempt && samples.isEmpty {
                    initialMisses += 1
                    if initialMisses < 3 { return }
                }
                rejection = .referenceMismatch
                phase = .rejected
                return
            }
            if let first = samples.first, !first.resembles(value) {
                rejection = .sampleContinuity
                phase = .rejected
                return
            }
            samples.append(value)
            if samples.count == 2 { phase = lockAttempt ? .finish : (blinkFirst ? .blink : .turn(direction)) }
            if samples.count == 4 { phase = .complete }
        case .blink:
            guard front && blinked else { return }
            phase = blinkFirst ? .turn(direction) : .finish
        case .turn(let side):
            // In an unmirrored camera buffer a turn to the user's left
            // moves the nose towards the right side of the image.
            let delta = side == .left ? yaw : -yaw
            guard delta >= 0.26 else {
                holdStart = nil
                streak = 0
                return
            }
            if holdStart == nil { holdStart = time }
            streak += 1
            if streak >= 2 && time - (holdStart ?? time) >= 0.075 {
                phase = .recenter
                streak = 0
            }
        case .recenter:
            streak = front ? streak + 1 : 0
            if streak >= 2 { phase = blinkFirst ? .finish : .blink }
        case .complete, .rejected: return
        }
    }
}
