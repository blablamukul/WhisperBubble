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

enum ComputerUseDisplaySize: String, Codable, Equatable, CaseIterable {
    case compact
    case standard
    case large
}

enum ComputerUseDisplayBlockType: String, Codable, Equatable, CaseIterable {
    case text
    case hero
    case heroMetric = "hero_metric"
    case metricGrid = "metric_grid"
    case keyValueList = "key_value_list"
    case detailList = "detail_list"
    case rankedList = "ranked_list"
    case comparisonList = "comparison_list"
    case scoreline
    case bullets
    case table
    case timeline
    case callout
    case quote
    case statusPill = "status_pill"
    case sourceNote = "source_note"
    case section
}

struct ComputerUseDisplayItem: Equatable, Codable {
    let label: String
    let value: String
    let detail: String
    let tone: ComputerUseDisplayTone
    let title: String
    let subtitle: String
    let caption: String
    let rank: String
    let badges: [String]

    var isEmpty: Bool {
        label.isEmpty
            && value.isEmpty
            && detail.isEmpty
            && title.isEmpty
            && subtitle.isEmpty
            && caption.isEmpty
            && rank.isEmpty
            && badges.isEmpty
    }

    func dictionaryValue() -> [String: Any] {
        [
            "label": label,
            "value": value,
            "detail": detail,
            "tone": tone.rawValue,
            "title": title,
            "subtitle": subtitle,
            "caption": caption,
            "rank": rank,
            "badges": badges
        ]
    }

    static func fromJSON(_ object: [String: Any], version: Int = 1) -> ComputerUseDisplayItem? {
        let item = ComputerUseDisplayItem(
            label: DisplaySpecSanitizer.string(object["label"], maxLength: 48),
            value: DisplaySpecSanitizer.string(object["value"], maxLength: version >= 2 ? 140 : 96),
            detail: DisplaySpecSanitizer.string(object["detail"], maxLength: version >= 2 ? 220 : 120),
            tone: DisplaySpecSanitizer.tone(object["tone"]),
            title: DisplaySpecSanitizer.string(object["title"], maxLength: 96),
            subtitle: DisplaySpecSanitizer.string(object["subtitle"], maxLength: 160),
            caption: DisplaySpecSanitizer.string(object["caption"], maxLength: 120),
            rank: DisplaySpecSanitizer.string(object["rank"], maxLength: 12),
            badges: DisplaySpecSanitizer.stringArray(object["badges"], maxItems: 4, maxLength: 28)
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
        case .hero, .heroMetric:
            return !value.isEmpty
        case .metricGrid, .keyValueList, .detailList, .rankedList, .comparisonList, .bullets, .timeline:
            return !items.isEmpty
        case .scoreline:
            return !home.isEmpty || !away.isEmpty || !homeScore.isEmpty || !awayScore.isEmpty
        case .table:
            return !headers.isEmpty && !rows.isEmpty
        case .callout, .section:
            return !title.isEmpty || !text.isEmpty || !items.isEmpty
        case .statusPill, .sourceNote:
            return !status.isEmpty || !value.isEmpty || !text.isEmpty
        }
    }

    var layoutUnits: Int {
        switch type {
        case .text:
            return max(2, min(5, (text.count / 72) + 2))
        case .hero:
            return 8
        case .heroMetric:
            return 5
        case .metricGrid:
            return 2 + Int(ceil(Double(min(items.count, 6)) / 2.0)) * 2
        case .keyValueList, .detailList:
            return 2 + min(items.count, 7) * 2
        case .rankedList:
            return 3 + min(items.count, 8) * 4
        case .comparisonList:
            return 3 + min(items.count, 8) * 3
        case .scoreline:
            return 5
        case .bullets:
            return 1 + min(items.count, 5) * 2
        case .table:
            return 4 + min(rows.count, 6) * 3
        case .timeline:
            return 3 + min(items.count, 6) * 3
        case .callout:
            return max(3, min(6, (text.count / 90) + 3))
        case .quote:
            return max(2, min(5, (text.count / 68) + 2))
        case .statusPill, .sourceNote:
            return 2
        case .section:
            return max(3, min(8, (text.count / 100) + 3 + items.count))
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

    static func fromJSON(_ object: [String: Any], version: Int = 1) -> ComputerUseDisplayBlock? {
        guard let type = DisplaySpecSanitizer.blockType(object["type"]) else {
            return nil
        }

        let headers = DisplaySpecSanitizer.stringArray(
            object["headers"],
            maxItems: version >= 2 ? 5 : 4,
            maxLength: version >= 2 ? 56 : 40
        )
        let rows = DisplaySpecSanitizer.rows(
            object["rows"],
            maxRows: version >= 2 ? 8 : 4,
            maxColumns: version >= 2 ? 5 : 4,
            maxLength: version >= 2 ? 140 : 64
        )

        let block = ComputerUseDisplayBlock(
            type: type,
            title: DisplaySpecSanitizer.string(object["title"], maxLength: 72),
            text: DisplaySpecSanitizer.string(object["text"], maxLength: version >= 2 ? 900 : 420, preservesNewlines: true),
            value: DisplaySpecSanitizer.string(object["value"], maxLength: version >= 2 ? 140 : 96),
            label: DisplaySpecSanitizer.string(object["label"], maxLength: 80),
            caption: DisplaySpecSanitizer.string(object["caption"], maxLength: 120),
            status: DisplaySpecSanitizer.string(object["status"], maxLength: 64),
            home: DisplaySpecSanitizer.string(object["home"], maxLength: 64),
            homeScore: DisplaySpecSanitizer.string(object["home_score"], maxLength: 16),
            away: DisplaySpecSanitizer.string(object["away"], maxLength: 64),
            awayScore: DisplaySpecSanitizer.string(object["away_score"], maxLength: 16),
            tone: DisplaySpecSanitizer.tone(object["tone"]),
            items: DisplaySpecSanitizer.items(object["items"], maxItems: version >= 2 ? 12 : 8, version: version),
            headers: headers,
            rows: DisplaySpecSanitizer.deduplicatedHeaderRows(headers: headers, rows: rows)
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
    let size: ComputerUseDisplaySize
    let source: String
    let timestamp: String
    let blocks: [ComputerUseDisplayBlock]

    var isRenderable: Bool {
        switch version {
        case 1:
            return surface == "result_card" && !blocks.isEmpty
        case 2:
            return ["result_card", "result_dashboard"].contains(surface) && !blocks.isEmpty
        default:
            return false
        }
    }

    var isDashboard: Bool {
        version >= 2 || surface == "result_dashboard" || size != .compact
    }

    var layoutUnits: Int {
        let blockUnits = blocks.reduce(0) { $0 + $1.layoutUnits }
        if isDashboard {
            let sizeBonus: Int
            switch size {
            case .compact:
                sizeBonus = 6
            case .standard:
                sizeBonus = 10
            case .large:
                sizeBonus = 14
            }
            return sizeBonus + blockUnits
        }
        return blocks.reduce(2) { $0 + $1.layoutUnits }
    }

    var copyText: String {
        var lines: [String] = []
        if !title.isEmpty {
            lines.append(title)
        }
        if !subtitle.isEmpty {
            lines.append(subtitle)
        }
        if !source.isEmpty {
            lines.append("Source: \(source)")
        }
        if !timestamp.isEmpty {
            lines.append("Updated: \(timestamp)")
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
            "size": size.rawValue,
            "source": source,
            "timestamp": timestamp,
            "blocks": blocks.map { $0.dictionaryValue() }
        ]
    }

    static func fromJSON(_ object: [String: Any]) -> ComputerUseDisplaySpec? {
        let rawVersion = DisplaySpecSanitizer.int(object["version"])
        let version = rawVersion == 0 ? 1 : rawVersion
        let surface = DisplaySpecSanitizer.string(object["surface"], maxLength: 32)
        let blocks = ((object["blocks"] as? [[String: Any]]) ?? [])
            .prefix(version >= 2 ? 10 : 6)
            .compactMap { ComputerUseDisplayBlock.fromJSON($0, version: version) }

        let spec = ComputerUseDisplaySpec(
            version: version,
            surface: surface.isEmpty ? "result_card" : surface,
            title: DisplaySpecSanitizer.string(object["title"], maxLength: 72),
            subtitle: DisplaySpecSanitizer.string(object["subtitle"], maxLength: 96),
            tone: DisplaySpecSanitizer.tone(object["tone"]),
            size: DisplaySpecSanitizer.displaySize(object["size"], version: version),
            source: DisplaySpecSanitizer.string(object["source"], maxLength: 80),
            timestamp: DisplaySpecSanitizer.string(object["timestamp"], maxLength: 64),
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
        case .hero, .heroMetric:
            let line = [value, label, caption]
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
            return [title, line]
        case .metricGrid, .keyValueList, .detailList:
            return [title] + items.map { item in
                item.copyLine
            }
        case .rankedList, .comparisonList, .timeline:
            return [title] + items.map(\.copyLine)
        case .section:
            return [title, text] + items.map(\.copyLine)
        case .callout:
            return [title, text]
        case .sourceNote:
            return [title, text.isEmpty ? value : text]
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

private extension ComputerUseDisplayItem {
    var copyLine: String {
        let primary = title.nilIfBlank ?? label.nilIfBlank ?? value.nilIfBlank ?? detail
        var secondaryParts = [String]()
        if let subtitle = subtitle.nilIfBlank {
            secondaryParts.append(subtitle)
        }
        if let value = value.nilIfBlank, value != primary {
            secondaryParts.append(value)
        }
        if let detail = detail.nilIfBlank {
            secondaryParts.append(detail)
        }
        if let caption = caption.nilIfBlank {
            secondaryParts.append(caption)
        }
        if !badges.isEmpty {
            secondaryParts.append(badges.joined(separator: ", "))
        }

        let body = secondaryParts.isEmpty
            ? primary
            : "\(primary) - \(secondaryParts.joined(separator: " - "))"

        return rank.nilIfBlank.map { "\($0). \(body)" } ?? body
    }
}

private extension String {
    var nilIfBlank: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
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

    static func displaySize(_ value: Any?, version: Int) -> ComputerUseDisplaySize {
        guard let raw = value as? String else {
            return version >= 2 ? .standard : .compact
        }
        return ComputerUseDisplaySize(
            rawValue: raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        ) ?? (version >= 2 ? .standard : .compact)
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

    static func items(_ value: Any?, maxItems: Int, version: Int) -> [ComputerUseDisplayItem] {
        ((value as? [[String: Any]]) ?? [])
            .prefix(maxItems)
            .compactMap { ComputerUseDisplayItem.fromJSON($0, version: version) }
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

    static func deduplicatedHeaderRows(headers: [String], rows: [[String]]) -> [[String]] {
        guard !headers.isEmpty, let first = rows.first else { return rows }
        let normalizedHeaders = normalizedRow(headers)
        let normalizedFirst = normalizedRow(first)
        guard normalizedHeaders == normalizedFirst else { return rows }
        return Array(rows.dropFirst())
    }

    private static func normalizedRow(_ row: [String]) -> [String] {
        row.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .components(separatedBy: .whitespacesAndNewlines)
                .joined(separator: " ")
        }
    }
}
