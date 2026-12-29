import SwiftUI

final class LevelIndicator: ObservableObject {
    enum Status { case ready, checking, native, fallback }
    @Published private(set) var status = Status.ready
    private var generation = 0
    private var checkPending = false
    private var lastRequest = -Double.infinity
    private var retry = -Double.infinity
    private var latest: (Zone,String,Double)?
    func cancelCheck() {
        generation += 1
        checkPending = false
        latest = nil
        lastRequest = -.infinity
        if status == .checking { status = .ready }
    }
    func reset() {
        cancelCheck()
        retry = -.infinity
        status = .ready
    }
    private func fallback() {
        guard let (zone,text,value) = latest else { return }
        cancelCheck()
        retry = ProcessInfo.processInfo.systemUptime + 20
        status = .fallback
        HUD.shared.show(zone,text,value,false)
    }
    func show(_ zone:Zone, _ text:String, _ value:Double) {
        let now = ProcessInfo.processInfo.systemUptime
        if now < retry {
            HUD.shared.show(zone,text,value,false)
            return
        }
        latest = (zone,text,value)
        let first = now-lastRequest > 0.65
        lastRequest = now
        guard systemIndicator(zone == .sound,value) else { fallback(); return }
        guard first, !checkPending else { return }
        checkPending = true
        status = .checking
        let expected = generation
        // Check once per burst, never for every trackpad frame. Allow cold startup.
        for delay in [0.13,0.38] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
                guard let self, self.generation == expected, self.checkPending else { return }
                if systemIndicatorVisible() {
                    self.checkPending = false
                    self.status = .native
                } else if delay > 0.3 {
                    self.fallback()
                }
            }
        }
    }
}

struct IndicatorStatus: View {
    @ObservedObject var indicator: LevelIndicator
    let overlay: Overlay
    private var statusText: String {
        guard overlay == .system else { return "Посмотреть индикаторы" }
        switch indicator.status {
        case .ready: return "Посмотреть индикаторы"
        case .checking: return "Проверяю индикатор…"
        case .native: return "Индикатор macOS показан"
        case .fallback: return "Включена шкала EdgePad"
        }
    }
    var body: some View {
        Text(statusText).foregroundStyle(.secondary).font(.callout)
            .help("Кнопки справа показывают текущий уровень без его изменения. Если macOS не вывела шкалу, её покажет EdgePad.")
    }
}
