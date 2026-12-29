import CoreVideo
import Foundation

// These cues measure the captured scene. None authenticates a person or
// grants any permissions. Keep camera coordinates and pulse samples in RAM.
struct SurfaceSample {
    let tint: Double
    let green: Double
    let light: Double
    let glare: Double
    let texture: Double
    let gray: [Double]
    static let width = 48
    static let height = 40

    static func read(_ image: CVPixelBuffer, box: CGRect) -> Self? {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
            box.width >= 0.1, box.height >= 0.1, box.minX >= 0, box.minY >= 0,
            box.maxX <= 1, box.maxY <= 1,
            CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(image) else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(image)
        let w = CVPixelBufferGetWidth(image)
        let h = CVPixelBufferGetHeight(image)
        guard w >= width, h >= height, stride >= w * 4 else { return nil }
        var values = [Double]()
        values.reserveCapacity(width * height)
        var r = 0.0
        var g = 0.0
        var b = 0.0
        var count = 0.0
        var highlights = 0.0
        var energy = 0.0
        for y in 0..<height {
            // Vision bounding boxes start at bottom left. BGRA rows start at the top.
            let v = (Double(y) + 0.5) / Double(height)
            let row = min(h - 1, max(0, Int((1 - box.maxY + v * box.height) * Double(h))))
            for x in 0..<width {
                let u = (Double(x) + 0.5) / Double(width)
                let col = min(w - 1, max(0, Int((box.minX + u * box.width) * Double(w))))
                let p = bytes.advanced(by: row * stride + 4 * col)
                let blue = Double(p[0])
                let green = Double(p[1])
                let red = Double(p[2])
                let light = (red + 2 * green + blue) / 4
                if x > 0 { energy += abs(light - values.last!) }
                if y > 0 { energy += abs(light - values[values.count - width]) }
                values.append(light)
                // Central forehead and two cheek regions. Avoid hair, mouth and eyes.
                if (v > 0.44 && v < 0.65 && abs(u - 0.5) > 0.10 && abs(u - 0.5) < 0.32)
                    || (v > 0.11 && v < 0.24 && abs(u - 0.5) < 0.20)
                {
                    count += 1
                    if light > 237 && max(red, green, blue) - min(red, green, blue) < 25 {
                        highlights += 1
                    }
                    r += red
                    g += green
                    b += blue
                }
            }
        }
        let total = r + g + b
        guard count > 0, total > 0 else { return nil }
        return Self(
            tint: (r - b) / total, green: g / total, light: total / (count * 3),
            glare: highlights / count, texture: energy / Double(values.count * 2), gray: values)
    }

    // Sparse block matching on a face-aligned grid. Subtract the median
    // displacement so moving the whole frame does not count as local motion.
    func flow(from old: Self) -> Double? {
        let w = Self.width
        guard gray.count == w * Self.height, old.gray.count == gray.count else { return nil }
        var vectors: [(Int, Int)] = []
        for y in stride(from: 6, through: 30, by: 8) {
            for x in stride(from: 7, through: 39, by: 8) {
                let center = y * w + x
                var contrast = 0.0
                for j in -2...2 {
                    for i in -2...2 {
                        contrast += abs(old.gray[center + j * w + i] - old.gray[center])
                    }
                }
                guard contrast > 100 else { continue }
                var best = Double.infinity
                var offset = (0, 0)
                for dy in -2...2 {
                    for dx in -2...2 {
                        let shift = dy * w + dx
                        var cost = Double(abs(dx) + abs(dy)) * 4
                        for j in -2...2 {
                            for i in -2...2 {
                                let k = center + j * w + i
                                cost += abs(gray[k + shift] - old.gray[k])
                            }
                        }
                        if cost < best {
                            best = cost
                            offset = (dx, dy)
                        }
                    }
                }
                vectors.append(offset)
            }
        }
        guard vectors.count >= 5 else { return nil }
        let mx = vectors.map(\.0).sorted()[vectors.count / 2]
        let my = vectors.map(\.1).sorted()[vectors.count / 2]
        return vectors.reduce(0.0) { $0 + hypot(Double($1.0 - mx), Double($1.1 - my)) } / Double(vectors.count)
    }
}

enum ScreenTone: Int, CaseIterable {
    case neutral = 0
    case warm = 1
    case cool = -1
}

struct LightCue: Equatable {
    let index: Int
    let tone: ScreenTone
}

struct SurfaceFeatures: Equatable {
    let response: Double
    let correlation: Double
    let texture: Double
    let reflection: Double
    let motion: Double?
    let periodicity: Double?
    let light: Double
    var responds: Bool { response > 0.0015 && correlation >= 0.58 }
    // Only summary features enter the local training set. No pulse trace,
    // absolute skin colour, faceprint, scenario name, or camera image.
    var inputs: [String: Double] {
        [
            "response": response, "correlation": correlation, "texture": texture,
            "reflection": reflection, "motion": motion ?? -1,
        ]
    }
    var usable: Bool {
        inputs.values.allSatisfy(\.isFinite) && (25...228).contains(light) && texture > 0.45
    }
}

struct LightProbe {
    // Smooth, local colour changes. The system display brightness never changes.
    static let neutralTime = 5.0
    static let colorTime = 0.62
    let pattern: [ScreenTone]
    private(set) var slot = -1
    private var start: Double?
    private var last: Double?
    private var colors = [Double]()
    private var means = [Double]()
    private var chroma = [(Double, Double)]()
    private var previous: SurfaceSample?
    private var motion = [Double]()
    private var brightness = [Double]()
    private var glare = [Double]()
    private var energy = [Double]()

    init() {
        var order = [ScreenTone.warm, .cool, .neutral, .warm, .cool, .neutral]
        repeat {
            order.shuffle()
        } while order.first == .neutral || zip(order, order.dropFirst()).contains { $0 == $1 }
        pattern = [.neutral] + order
    }
    var cue: LightCue? {
        guard pattern.indices.contains(slot) else { return nil }
        return .init(index: slot, tone: pattern[slot])
    }
    enum Step {
        case display(LightCue)
        case measuring, invalid
        case finished(SurfaceFeatures)
    }

    // Acknowledge from the main thread once the view has adopted the new tone.
    // The following settling interval also excludes queued, pre-change frames.
    mutating func presented(_ cue: LightCue, at time: Double) {
        guard time.isFinite, self.cue == cue, start == nil else { return }
        start = time
    }

    mutating func observe(_ value: SurfaceSample, at time: Double) -> Step {
        guard time.isFinite, time > (last ?? -.infinity), time - (last ?? time) < 0.38,
            value.tint.isFinite, value.green.isFinite, value.light.isFinite,
            value.glare.isFinite, value.texture.isFinite
        else { return .invalid }
        last = time
        if slot < 0 {
            slot = 0
            return .display(cue!)
        }
        guard let start else { return .measuring }
        let delta = time - start
        guard delta >= 0.22 else { return .measuring }
        if slot == 0 {
            if let previous, let vector = value.flow(from: previous) { motion.append(vector) }
            previous = value
            chroma.append((delta, value.green))
            brightness.append(value.light)
            glare.append(value.glare)
            energy.append(value.texture)
            if delta < Self.neutralTime { return .measuring }
            guard chroma.count >= 28 else { return .invalid }
            previous = nil
        } else {
            colors.append(value.tint)
            if delta < Self.colorTime { return .measuring }
            guard colors.count >= 3 else { return .invalid }
            means.append(colors.sorted()[colors.count / 2])
            colors.removeAll(keepingCapacity: true)
        }
        slot += 1
        self.start = nil
        if let cue { return .display(cue) }
        let x = pattern.dropFirst().map { Double($0.rawValue) }
        let avg = means.reduce(0, +) / Double(means.count)
        let covariance = zip(x, means).reduce(0.0) { $0 + $1.0 * ($1.1 - avg) }
        let variance = means.reduce(0.0) { $0 + pow($1 - avg, 2) }
        let feature = SurfaceFeatures(
            response: covariance / 4,
            correlation: covariance / max(1e-8, sqrt(4 * variance)),
            texture: energy.sorted()[energy.count / 2], reflection: glare.reduce(0, +) / Double(glare.count),
            motion: motion.count < 8 ? nil : motion.reduce(0, +) / Double(motion.count),
            periodicity: Self.periodicity(chroma), light: brightness.sorted()[brightness.count / 2])
        return feature.usable ? .finished(feature) : .invalid
    }

    // rPPG-style diagnostic only. Fit a periodic component to normalized green
    // at the actual sample times. Video and lighting flicker can also contain it.
    static func periodicity(_ points: [(Double, Double)]) -> Double? {
        guard points.count >= 36, let first = points.first, let last = points.last,
            last.0 - first.0 >= 4, points.allSatisfy({ $0.0.isFinite && $0.1.isFinite })
        else { return nil }
        let n = Double(points.count)
        let mean = points.reduce(0.0) { $0 + $1.1 } / n
        let midpoint = points.reduce(0.0) { $0 + $1.0 } / n
        let diff = points.map { ($0.0 - midpoint, $0.1 - mean) }
        let trend = diff.reduce(0.0) { $0 + $1.0 * $1.1 } / max(1e-8, diff.reduce(0.0) { $0 + $1.0 * $1.0 })
        let signal = diff.map { ($0.0, $0.1 - trend * $0.0) }
        let variance = signal.reduce(0.0) { $0 + $1.1 * $1.1 }
        guard variance > 1e-9 else { return nil }
        var best = 0.0
        for step in 15...60 {
            let omega = Double(step) * 0.05 * 2 * Double.pi
            var a = 0.0
            var b = 0.0
            for (t, s) in signal {
                a += s * sin(t * omega)
                b += s * cos(t * omega)
            }
            best = max(best, 2 * (a * a + b * b) / (n * variance))
        }
        return min(1, best)
    }
}
