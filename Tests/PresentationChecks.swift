import CoreVideo
import Foundation

@main enum PresentationChecks {
    static var checks = 0
    static func check(_ ok: Bool, _ why: String) {
        precondition(ok, why)
        checks += 1
    }
    static func sample(_ tint: Double, _ green: Double = 0.34) -> SurfaceSample {
        .init(tint: tint, green: green, light: 120, glare: 0.02, texture: 4, gray: [])
    }
    static func simulate(_ strength: Double, fps: Double) -> SurfaceFeatures? {
        var probe = LightProbe()
        var t = 0.0
        for _ in 0..<900 {
            let code = Double(probe.cue?.tone.rawValue ?? 0)
            let s = sample(0.13 + code * strength, 0.34 + 0.002 * sin(1.2 * 2 * Double.pi * t))
            switch probe.observe(s, at: t) {
            case .display(let cue): probe.presented(cue, at: t)
            case .measuring: break
            case .invalid: return nil
            case .finished(let result): return result
            }
            t += 1 / fps
        }
        return nil
    }
    static func testProbe() {
        for speed in [12.0, 20, 30] {
            for _ in 0..<8 {
                guard let responding = simulate(0.009, fps: speed), let flat = simulate(0, fps: speed),
                    let inverse = simulate(-0.02, fps: speed)
                else { fatalError("incomplete probe") }
                check(responding.responds, "correlated response")
                check(responding.periodicity ?? 0 > 0.8, "periodic modulation")
                check(!flat.responds && !inverse.responds, "flat or inverted response")
                check(
                    ProbeReport(features: flat, modelAccepted: true).rejection == .noResponse,
                    "classifier cannot override veto")
                check(
                    ProbeReport(features: responding, modelAccepted: false).rejection == .classifier,
                    "ML rejection")
                check(ProbeReport(features: responding, modelAccepted: true).rejection == nil, "pass cues")
            }
        }
        var p = LightProbe()
        guard case .display(let cue) = p.observe(sample(0), at: 1) else { fatalError() }
        p.presented(.init(index: 1, tone: .warm), at: 1)
        for i in 1...150 { _ = p.observe(sample(0), at: 1 + Double(i) / 20) }
        check(p.cue == cue, "unacknowledged view never advances")
        guard case .invalid = p.observe(sample(0), at: 9) else { fatalError("gap") }
        guard case .invalid = p.observe(sample(0), at: 8) else { fatalError("timestamp regression") }
        guard case .invalid = p.observe(sample(.nan), at: 8.51) else { fatalError("bad color") }
        check(simulate(0.012, fps: 4) == nil, "low frame rate discarded")
        check(LightProbe.periodicity((0..<120).map { (Double($0) / 20, 0.35) }) == nil, "constant signal")
        check(LightProbe.periodicity([]) == nil, "empty signal")
    }
    static func testFrames() {
        var buffer: CVPixelBuffer?
        check(
            CVPixelBufferCreate(kCFAllocatorDefault, 160, 120, kCVPixelFormatType_32BGRA, nil, &buffer) == 0,
            "buffer")
        let frame = buffer!
        func fill(_ distorted: Bool) {
            CVPixelBufferLockBaseAddress(frame, [])
            defer { CVPixelBufferUnlockBaseAddress(frame, []) }
            let bytes = CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<120 {
                for x in 0..<160 {
                    let i = y * CVPixelBufferGetBytesPerRow(frame) + x * 4
                    let a = (x + (distorted && y > 55 ? 3 : 0)) / 5
                    bytes[i] = UInt8(40 + (a % 3) * 55)
                    bytes[i + 1] = UInt8(100 + (y % 6) * 6)
                    bytes[i + 2] = 180
                    bytes[i + 3] = 255
                }
            }
        }
        fill(false)
        let box = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        let sample = SurfaceSample.read(frame, box: box)!
        check(sample.tint > 0 && sample.glare == 0, "BGRA region colors")
        check(sample.flow(from: sample) == 0, "no apparent motion")
        fill(true)
        check((SurfaceSample.read(frame, box: box)!.flow(from: sample) ?? 0) > 0, "local motion")
        let outside = CGRect(x: 0.9, y: 0, width: 0.2, height: 0.5)
        check(SurfaceSample.read(frame, box: outside) == nil, "reject invalid crop")
    }
    static func testClassifier() throws {
        func data(_ live: Bool, _ i: Int) -> SurfaceFeatures {
            .init(
                response: (live ? 0.020 : 0.0001) + Double(i) * 0.0001, correlation: live ? 0.99 : 0.04,
                texture: 3.0, reflection: 0, motion: nil, periodicity: nil, light: 120)
        }
        var training = TrainingSet()
        check((try? training.fit()) == nil, "empty training set")
        check(!training.append(data(false, 0), for: .monitor), "evaluation-only category")
        for kind in TrainingSet.kinds {
            for i in 0..<TrainingSet.perKind {
                check(training.append(data(kind.owner, i), for: kind), "training sample")
            }
            check(!training.append(data(kind.owner, 12), for: kind), "cap class size")
        }
        check(training.ready, "balanced training")
        let model = try LocalClassifier(data: training.fit())
        let positive = try model.predict(data(true, 7).inputs)
        let negative = try model.predict(data(false, 7).inputs)
        check(positive && !negative, "Core ML round trip on synthetic features")
        check((try? model.predict([:])) == nil, "missing fields")
        check((try? LocalClassifier(data: Data())) == nil, "empty model")
        var constant = TrainingSet()
        for kind in TrainingSet.kinds {
            for _ in 0..<TrainingSet.perKind { _ = constant.append(data(true, 0), for: kind) }
        }
        check((try? constant.fit()) == nil, "uninformative subjects")
    }
    static func testAccounting() throws {
        var log = TrialLog()
        check(log.empty && log[.day].errorRate(.day) == nil, "no fake zero")
        for outcome in [TrialResult.timeout, .cancelled, .invalid] {
            log.record(.print, outcome, seconds: 10)
        }
        check(log[.print].completed == 0 && log[.print].excluded == 3, "inconclusive attempts")
        for kind in TrialKind.allCases {
            for outcome in [TrialResult.match, .mismatch, .classifier, .noResponse] {
                log.record(kind, outcome, seconds: 2)
            }
            check(log[kind].completed == 4 && log[kind].average == 2, "denominator")
            check(log[kind].errorRate(kind) == (kind.owner ? 0.75 : 0.25), "error by category")
        }
        let flat = simulate(0, fps: 20)!
        log.record(.phone, .noResponse, seconds: 9, report: ProbeReport(features: flat, modelAccepted: true))
        check(log[.phone].lightAccepted == 0 && log[.phone].modelAccepted == 1, "independent decisions")
        check(log[.phone].probes == 1 && log[.phone].modelTested == 1, "model coverage")
        log.record(.phone, .cancelled, seconds: 5, report: ProbeReport(features: flat, modelAccepted: true))
        check(log[.phone].probes == 1, "exclude cancellation")
        let bytes = try JSONEncoder().encode(log)
        let restored = try JSONDecoder().decode(TrialLog.self, from: bytes)
        check(restored == log, "storage")
        let csv = log.csv(trained: true)
        check(csv.split(separator: "\n").count == 8, "CSV categories")
        check(
            csv.split(separator: "\n").allSatisfy {
                $0.split(separator: ",", omittingEmptySubsequences: false).count == 20
            }, "column alignment")
        check(log.csv(trained: true, recognize: true).contains("recognize+local,print"), "RecognizeMe CSV")
        check(csv.contains("local,print,4,1,1,1,1,1,1,1,2.0,0.25"), "CSV separation")
        check(!csv.contains("vector") && !csv.contains("tint") && !csv.contains("pulse"), "no signals in CSV")
    }
    static func main() throws {
        testProbe()
        testFrames()
        try testClassifier()
        try testAccounting()
        print("\(checks) presentation checks passed. Synthetic inputs only.")
    }
}
