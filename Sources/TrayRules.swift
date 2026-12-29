import Foundation

struct TrayRules {
    var pinned: Set<String>
    let owner: String

    func managed(_ bundle: String) -> Bool {
        !bundle.isEmpty && bundle != owner && !bundle.lowercased().hasPrefix("com.apple.")
    }

    func hidden(_ found: Set<String>) -> Set<String> {
        Set(found.filter { managed($0) && !pinned.contains($0) })
    }

    // Unidentified and newly launched apps should keep their original visibility.
    func visible(_ running: Set<String>, hiding: Set<String>) -> [String] {
        running.subtracting(hidden(hiding)).union([owner]).filter { !$0.isEmpty }.sorted()
    }

    static func canFold(enabled: Bool, trusted: Bool, installed: Bool, expanded: Bool,
                        count: Int) -> Bool {
        enabled && trusted && installed && !expanded && count > 0
    }
}

// Keep short rows balanced, including when a pin removes one icon.
struct TrayLayout {
    let count: Int
    var columns: Int {
        switch count {
        case ...6: return max(1,count)
        case 7...8: return 4
        case 9...10: return 5
        case 13...15: return 5
        default: return 6
        }
    }
    var rows: Int { (count + columns - 1) / columns }
    var visibleRows: Int { min(4,rows) }
    var width: CGFloat { max(266,CGFloat(columns)*52+24) }
    func range(_ row: Int) -> Range<Int> {
        guard row >= 0 && row < rows else { return 0..<0 }
        let start = row * columns
        return start..<min(count,start + columns)
    }
    var label: String {
        let noun: String
        switch (count % 100,count % 10) {
        case (11...14,_): noun = "значков"
        case (_,1): noun = "значок"
        case (_,2...4): noun = "значка"
        default: noun = "значков"
        }
        return "\(count) \(noun)"
    }
}
