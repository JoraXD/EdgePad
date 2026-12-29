import Foundation

enum TrialKind: String, CaseIterable, Codable {
    case day, night, other, print, phone, monitor, generated
    var title: String {
        switch self {
        case .day: "Я при свете"
        case .night: "Я в полумраке"
        case .other: "Другой человек"
        case .print: "Фотография"
        case .phone: "Видео на телефоне"
        case .monitor: "Видео на мониторе"
        case .generated: "Синтетическое видео"
        }
    }
    var owner: Bool { self == .day || self == .night }
    var target: Int { owner ? 100 : 300 }
}

enum ProbeMode: Equatable {
    case train(TrialKind)
    case trial(TrialKind)
    var training: Bool {
        if case .train = self { return true }
        return false
    }
}

enum TrialResult: String, Codable {
    case match, mismatch, noResponse, classifier, timeout, invalid, cancelled
    var title: String {
        switch self {
        case .match: "Совпадение"
        case .mismatch: "Лицо не совпало"
        case .noResponse: "Слабый отклик на свет"
        case .classifier: "Core ML отклонил образец"
        case .timeout: "Время вышло"
        case .invalid: "Недостаточно данных"
        case .cancelled: "Отменено"
        }
    }
    var conclusive: Bool { self != .invalid && self != .cancelled && self != .timeout }
}

struct TrialCounts: Codable, Equatable {
    var matched = 0, mismatched = 0, light = 0, classifier = 0
    var invalid = 0, timeouts = 0, cancelled = 0
    var completed: Int { matched + mismatched + light + classifier }
    var excluded: Int { invalid + timeouts + cancelled }
    var seconds = 0.0
    var probes = 0, lightAccepted = 0, modelTested = 0, modelAccepted = 0
    var flowAvailable = 0, periodicityAvailable = 0
    var frameLight = 0.0
    var average: Double? { completed == 0 ? nil : seconds / Double(completed) }
    func errorRate(_ kind: TrialKind) -> Double? {
        guard completed > 0 else { return nil }
        return Double(kind.owner ? completed - matched : matched) / Double(completed)
    }
    mutating func record(_ result: TrialResult, elapsed: Double, report: ProbeReport? = nil) {
        guard elapsed.isFinite, elapsed >= 0 else {
            invalid += 1
            return
        }
        if result.conclusive { seconds += elapsed }
        // Count independent probe decisions even when the subsequent motion
        // phase times out. Never infer secondary outcomes from the final verdict.
        if result != .cancelled, let report, report.features.usable {
            probes += 1
            if report.features.responds { lightAccepted += 1 }
            if let accepted = report.modelAccepted {
                modelTested += 1
                if accepted { modelAccepted += 1 }
            }
            if report.features.motion != nil { flowAvailable += 1 }
            if report.features.periodicity != nil { periodicityAvailable += 1 }
            frameLight += report.features.light
        }
        switch result {
        case .match: matched += 1
        case .mismatch: mismatched += 1
        case .noResponse: light += 1
        case .classifier: classifier += 1
        case .invalid: invalid += 1
        case .timeout: timeouts += 1
        case .cancelled: cancelled += 1
        }
    }
}

// A calibration change starts a fresh cohort. No attempt-level history,
// biometric measurements, dates, source identifiers or photos are retained.
struct TrialLog: Codable, Equatable {
    private var totals: [String: TrialCounts] = [:]
    subscript(_ kind: TrialKind) -> TrialCounts { totals[kind.rawValue] ?? TrialCounts() }
    mutating func record(_ kind: TrialKind, _ result: TrialResult, seconds: Double, report: ProbeReport? = nil)
    {
        totals[kind.rawValue, default: TrialCounts()].record(result, elapsed: seconds, report: report)
    }
    var empty: Bool { totals.isEmpty }
    func csv(trained: Bool, recognize: Bool = false) -> String {
        var lines = [
            "version,model,scenario,complete,match,mismatch,light_reject,model_reject,timeout,invalid,cancelled,mean_seconds,error_rate,probes,light_pass,model_tested,model_pass,flow_available,periodicity_available,mean_frame_level"
        ]
        for kind in TrialKind.allCases {
            let item = self[kind]
            let columns =
                ["1.11.0", (recognize ? "recognize+" : "") + (trained ? "local" : "light"), kind.rawValue]
                + [
                    item.completed, item.matched, item.mismatched, item.light, item.classifier,
                    item.timeouts, item.invalid, item.cancelled,
                ].map(String.init) + [
                    item.average.map { String($0) } ?? "", item.errorRate(kind).map { String($0) } ?? "",
                ]
            let counts = [
                item.probes, item.lightAccepted, item.modelTested, item.modelAccepted, item.flowAvailable,
                item.periodicityAvailable,
            ].map(String.init)
            let level = item.probes > 0 ? String(item.frameLight / Double(item.probes)) : ""
            lines.append((columns + counts + [level]).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

struct ProbeReport {
    let features: SurfaceFeatures
    let modelAccepted: Bool?
    var rejection: TrialResult? {
        if !features.usable { return .invalid }
        if !features.responds { return .noResponse }
        if modelAccepted == false { return .classifier }
        return nil
    }
}
