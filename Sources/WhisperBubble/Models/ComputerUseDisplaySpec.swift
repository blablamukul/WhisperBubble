import Foundation

enum ComputerUseDisplayTone: String, Codable, Equatable, CaseIterable {
    case neutral
    case blue
    case green
    case amber
    case red
    case purple
    case warm
    case cool
    case sport
}

enum ComputerUseDisplayBlockType: String, Codable, Equatable, CaseIterable {
    case text
    case heroMetric = "hero_metric"
    case metricGrid = "metric_grid"
    case keyValueList = "key_value_list"
    case scoreline
    case bullets
    case table
    case quote
    case statusPill = "status_pill"
}

struct ComputerUseDisplayItem: Equatable, Codable {
    let label: String
    let value: String
    let detail: String
    let tone: ComputerUseDisplayTone

    var isEmpty: Bool {
        label.isEmpty && value.isEmpty && detail.isEmpty
    }

    func dictionaryValue() -> [String: Any] {
        [
            "label": label,
            "value": value,
            "detail": detail,
            "tone": tone.rawValue
        ]
    }

    static func fromJSON(_ object: [String: Any]) -> ComputerUseDisplayItem? {
        let item = ComputerUseDisplayItem(
            label: DisplaySpecSanitizer.string(object["label"], maxLength: 48),
            value: DisplaySpecSanitizer.string(object["value"], maxLength: 96),
            detail: DisplaySpecSanitizer.string(object["detail"], maxLength: 120),
            tone: DisplaySpecSanitizer.tone(object["tone"])
        )
        return item.isEmpty ? nil : item
    }
}

struct ComputerUseDisplayBlock: Equatable, Codable {
    let type: ComputerUseDisplayBlockType
    let title: String
    let text: String
    let value: String
    let label: String
    let caption: String
    let status: String
    let home: String
    let homeScore: String
    let away: String
    let awayScore: String
    let tone: ComputerUseDisplayTone
    let items: [ComputerUseDisplayItem]
    let headers: [String]
    let rows: [[String]]

    var isRenderable: Bool {
        switch type {
        case .text, .quote:
            return !text.isEmpty || !title.isEmpty
        case .heroMetric:
            return !value.isEmpty
        case .metricGrid, .keyValueList, .bullets:
            return !items.isEmpty
        case .scoreline:
            return !home.isEmpty || !away.isEmpty || !homeScore.isEmpty || !awayScore.isEmpty
        case .table:
            return !headers.isEmpty && !rows.isEmpty
        case .statusPill:
            return !status.isEmpty || !value.isEmpty || !text.isEmpty
        }
    }

    var layoutUnits: Int {
        switch type {
        case .text:
            return max(2, min(5, (text.count / 72) + 2))
        case .heroMetric:
            return 4
        case .metricGrid:
            return 2 + Int(ceil(Double(min(items.count, 6)) / 2.0)) * 2
        case .keyValueList:
            return 1 + min(items.count, 5) * 2
        case .scoreline:
            return 5
        case .bullets:
            return 1 + min(items.count, 5) * 2
        case .table:
            return 3 + min(rows.count, 3) * 2
        case .quote:
            return max(2, min(5, (text.count / 68) + 2))
        case .statusPill:
            return 2
        }
    }

    func dictionaryValue() -> [String: Any] {
        [
            "type": type.rawValue,
            "title": title,
            "text": text,
            "value": value,
            "label": label,
            "caption": caption,
            "status": status,
            "home": home,
            "home_score": homeScore,
            "away": away,
            "away_score": awayScore,
            "tone": tone.rawValue,
            "items": items.map { $0.dictionaryValue() },
            "headers": headers,
            "rows": rows
        ]
    }

    static func fromJSON(_ object: [String: Any]) -> ComputerUseDisplayBlock? {
        guard let type = DisplaySpecSanitizer.blockType(object["type"]) else {
            return nil
        }

        let block = ComputerUseDisplayBlock(
            type: type,
            title: DisplaySpecSanitizer.string(object["title"], maxLength: 72),
            text: DisplaySpecSanitizer.string(object["text"], maxLength: 420, preservesNewlines: true),
            value: DisplaySpecSanitizer.string(object["value"], maxLength: 96),
            label: DisplaySpecSanitizer.string(object["label"], maxLength: 80),
            caption: DisplaySpecSanitizer.string(object["caption"], maxLength: 120),
            status: DisplaySpecSanitizer.string(object["status"], maxLength: 64),
            home: DisplaySpecSanitizer.string(object["home"], maxLength: 64),
            homeScore: DisplaySpecSanitizer.string(object["home_score"], maxLength: 16),
            away: DisplaySpecSanitizer.string(object["away"], maxLength: 64),
            awayScore: DisplaySpecSanitizer.string(object["away_score"], maxLength: 16),
            tone: DisplaySpecSanitizer.tone(object["tone"]),
            items: DisplaySpecSanitizer.items(object["items"]),
            headers: DisplaySpecSanitizer.stringArray(object["headers"], maxItems: 4, maxLength: 40),
            rows: DisplaySpecSanitizer.rows(object["rows"], maxRows: 4, maxColumns: 4, maxLength: 64)
        )
        return block.isRenderable ? block : nil
    }
}

struct ComputerUseDisplaySpec: Equatable, Codable {
    let version: Int
    let surface: String
    let title: String
    let subtitle: String
    let tone: ComputerUseDisplayTone
    let blocks: [ComputerUseDisplayBlock]

    var isRenderable: Bool {
        version == 1 && surface == "result_card" && !blocks.isEmpty
    }

    var layoutUnits: Int {
        blocks.reduce(2) { $0 + $1.layoutUnits }
    }

    var copyText: String {
        var lines: [String] = []
        if !title.isEmpty {
            lines.append(title)
        }
        if !subtitle.isEmpty {
            lines.append(subtitle)
        }

        for block in blocks {
            lines.append(contentsOf: block.copyLines)
        }

        return lines
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }

    func dictionaryValue() -> [String: Any] {
        [
            "version": version,
            "surface": surface,
            "title": title,
            "subtitle": subtitle,
            "tone": tone.rawValue,
            "blocks": blocks.map { $0.dictionaryValue() }
        ]
    }

    static func fromJSON(_ object: [String: Any]) -> ComputerUseDisplaySpec? {
        let version = DisplaySpecSanitizer.int(object["version"])
        let surface = DisplaySpecSanitizer.string(object["surface"], maxLength: 32)
        let blocks = ((object["blocks"] as? [[String: Any]]) ?? [])
            .prefix(6)
            .compactMap(ComputerUseDisplayBlock.fromJSON)

        let spec = ComputerUseDisplaySpec(
            version: version == 0 ? 1 : version,
            surface: surface.isEmpty ? "result_card" : surface,
            title: DisplaySpecSanitizer.string(object["title"], maxLength: 72),
            subtitle: DisplaySpecSanitizer.string(object["subtitle"], maxLength: 96),
            tone: DisplaySpecSanitizer.tone(object["tone"]),
            blocks: blocks
        )

        return spec.isRenderable ? spec : nil
    }
}

private extension ComputerUseDisplayBlock {
    var copyLines: [String] {
        switch type {
        case .text, .quote:
            return [title, text]
        case .heroMetric:
            let line = [value, label, caption]
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
            return [title, line]
        case .metricGrid, .keyValueList:
            return [title] + items.map { item in
                item.label.isEmpty ? item.value : "\(item.label): \(item.value)"
            }
        case .scoreline:
            let score = "\(home) \(homeScore)-\(awayScore) \(away)"
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return [title, score, status, caption]
        case .bullets:
            return [title] + items.map { "- \($0.value.isEmpty ? $0.label : $0.value)" }
        case .table:
            let headerLine = headers.joined(separator: " | ")
            let rowLines = rows.map { $0.joined(separator: " | ") }
            return [title, headerLine] + rowLines
        case .statusPill:
            return [title, status.isEmpty ? value : status, text]
        }
    }
}

private enum DisplaySpecSanitizer {
    static func string(
        _ value: Any?,
        maxLength: Int,
        preservesNewlines: Bool = false
    ) -> String {
        let raw: String
        if let string = value as? String {
            raw = string
        } else if let number = value as? NSNumber {
            raw = number.stringValue
        } else {
            raw = ""
        }

        let cleaned: String
        if preservesNewlines {
            cleaned = raw
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        } else {
            cleaned = raw
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }

        guard cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(max(0, maxLength - 1))).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    static func int(_ value: Any?) -> Int {
        if let int = value as? Int {
            return int
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let string = value as? String {
            return Int(string) ?? 0
        }
        return 0
    }

    static func tone(_ value: Any?) -> ComputerUseDisplayTone {
        guard let raw = value as? String else { return .neutral }
        return ComputerUseDisplayTone(
            rawValue: raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        ) ?? .neutral
    }

    static func blockType(_ value: Any?) -> ComputerUseDisplayBlockType? {
        guard let raw = value as? String else { return nil }
        return ComputerUseDisplayBlockType(
            rawValue: raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "-", with: "_")
                .replacingOccurrences(of: " ", with: "_")
        )
    }

    static func items(_ value: Any?) -> [ComputerUseDisplayItem] {
        ((value as? [[String: Any]]) ?? [])
            .prefix(8)
            .compactMap(ComputerUseDisplayItem.fromJSON)
    }

    static func stringArray(_ value: Any?, maxItems: Int, maxLength: Int) -> [String] {
        guard let values = value as? [Any] else { return [] }
        return values
            .prefix(maxItems)
            .map { string($0, maxLength: maxLength) }
            .filter { !$0.isEmpty }
    }

    static func rows(_ value: Any?, maxRows: Int, maxColumns: Int, maxLength: Int) -> [[String]] {
        if let rows = value as? [[String]] {
            return rows.prefix(maxRows).compactMap { row in
                let cells = row
                    .prefix(maxColumns)
                    .map { string($0, maxLength: maxLength) }
                return cells.contains(where: { !$0.isEmpty }) ? cells : nil
            }
        }

        guard let rows = value as? [[Any]] else { return [] }
        return rows.prefix(maxRows).compactMap { row in
            let cells = row
                .prefix(maxColumns)
                .map { string($0, maxLength: maxLength) }
            return cells.contains(where: { !$0.isEmpty }) ? cells : nil
        }
    }
}
