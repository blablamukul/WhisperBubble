import SwiftUI

struct ResultDisplaySpecView: View {
    let spec: ResultDisplaySpec

    var body: some View {
        VStack(alignment: .leading, spacing: spec.isDashboard ? 14 : 10) {
            contextStrip

            ForEach(Array(spec.blocks.enumerated()), id: \.offset) { index, block in
                ResultDisplayBlockView(
                    block: block,
                    inheritedTone: spec.tone,
                    isDashboard: spec.isDashboard
                )
                .transition(
                    .opacity
                        .combined(with: .scale(scale: 0.985, anchor: .top))
                )
                .animation(
                    .easeOut(duration: 0.24).delay(Double(min(index, 4)) * 0.035),
                    value: spec.blocks.count
                )
            }
        }
    }

    @ViewBuilder
    private var contextStrip: some View {
        let chips = [spec.source.nilIfBlank, spec.timestamp.nilIfBlank]
            .compactMap { $0 }
        if spec.isDashboard, !chips.isEmpty {
            HStack(spacing: 6) {
                ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                    Text(chip)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct ResultDisplayBlockView: View {
    let block: ResultDisplayBlock
    let inheritedTone: ResultDisplayTone
    let isDashboard: Bool

    private var tone: ResultDisplayTone {
        block.tone == .neutral ? inheritedTone : block.tone
    }

    var body: some View {
        switch block.type {
        case .text:
            textBlock
        case .hero, .heroMetric:
            heroBlock(prominent: block.type == .hero)
        case .metricGrid:
            metricGridBlock
        case .keyValueList:
            keyValueListBlock(compact: true)
        case .detailList:
            keyValueListBlock(compact: false)
        case .rankedList:
            rankedListBlock
        case .comparisonList:
            comparisonListBlock
        case .scoreline:
            scorelineBlock
        case .bullets:
            bulletsBlock
        case .table:
            tableBlock
        case .timeline:
            timelineBlock
        case .callout:
            calloutBlock
        case .quote:
            quoteBlock
        case .statusPill:
            statusPillBlock
        case .sourceNote:
            sourceNoteBlock
        case .section:
            sectionBlock
        }
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            Text(block.text)
                .font(.system(size: isDashboard ? 12.5 : 11, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(isDashboard ? 9 : 5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .widgetSurface(isDashboard: isDashboard, tone: tone, isTinted: false)
    }

    private func heroBlock(prominent: Bool) -> some View {
        HStack(alignment: .center, spacing: prominent || isDashboard ? 16 : 12) {
            VStack(alignment: .leading, spacing: prominent || isDashboard ? 7 : 3) {
                if !block.title.isEmpty {
                    Text(block.title)
                        .font(.system(size: prominent || isDashboard ? 13 : 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(block.value)
                    .font(.system(size: prominent || isDashboard ? 42 : 32, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)

                if !block.caption.isEmpty {
                    Text(block.caption)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 10)

            VStack(alignment: .trailing, spacing: 7) {
                if !block.label.isEmpty {
                    Text(block.label)
                        .font(.system(size: prominent || isDashboard ? 15 : 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !block.status.isEmpty {
                    tonePill(block.status)
                }
            }
        }
        .widgetSurface(isDashboard: isDashboard || prominent, tone: tone, isTinted: true)
    }

    private var metricGridBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(Array(block.items.prefix(isDashboard ? 8 : 6).enumerated()), id: \.offset) { _, item in
                    metricPill(item)
                }
            }
        }
    }

    private func keyValueListBlock(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(isDashboard ? 8 : 5).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.label.nilIfBlank ?? item.title.nilIfBlank ?? "Detail")
                        .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(compact ? 1 : 2)
                        .frame(width: isDashboard ? 118 : 86, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.value.nilIfBlank ?? item.subtitle.nilIfBlank ?? item.detail)
                            .font(.system(size: compact ? 11 : 12, weight: compact ? .regular : .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(compact ? 2 : 4)
                            .fixedSize(horizontal: false, vertical: true)
                            .monospacedDigit()

                        if !compact, let detail = item.detail.nilIfBlank, detail != item.value {
                            Text(detail)
                                .font(.system(size: 10.5, weight: .regular))
                                .foregroundStyle(.tertiary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
        }
        .widgetSurface(isDashboard: isDashboard && !compact, tone: tone, isTinted: false)
    }

    private var rankedListBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(isDashboard ? 8 : 4).enumerated()), id: \.offset) { index, item in
                rankedRow(item, fallbackRank: index + 1)
            }
        }
    }

    private var comparisonListBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(isDashboard ? 8 : 4).enumerated()), id: \.offset) { _, item in
                comparisonRow(item)
            }
        }
    }

    private var scorelineBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                teamName(block.home)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(scoreText)
                    .font(.system(size: isDashboard ? 34 : 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .lineLimit(1)

                teamName(block.away)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            HStack(spacing: 7) {
                if !block.status.isEmpty {
                    tonePill(block.status)
                }
                if !block.caption.isEmpty {
                    Text(block.caption)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
        .widgetSurface(isDashboard: isDashboard, tone: tone, isTinted: true)
    }

    private var bulletsBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(isDashboard ? 7 : 5).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(.secondary)
                        .frame(width: 4.5, height: 4.5)
                        .offset(y: -1)

                    Text(item.value.nilIfBlank ?? item.label.nilIfBlank ?? item.title)
                        .font(.system(size: isDashboard ? 12 : 10.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(isDashboard ? 3 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .widgetSurface(isDashboard: isDashboard, tone: tone, isTinted: false)
    }

    private var tableBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.rows.prefix(isDashboard ? 8 : 4).enumerated()), id: \.offset) { _, row in
                tableCard(row)
            }
        }
    }

    private var timelineBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(isDashboard ? 7 : 5).enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 4) {
                        Circle()
                            .fill(index == 0 ? Color.primary : Color.secondary)
                            .frame(width: 8, height: 8)
                        if index < min(block.items.count, isDashboard ? 7 : 5) - 1 {
                            Rectangle()
                                .fill(.tertiary)
                                .frame(width: 2, height: 30)
                        }
                    }
                    .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title.nilIfBlank ?? item.label.nilIfBlank ?? item.value)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        if let detail = item.detail.nilIfBlank ?? item.subtitle.nilIfBlank {
                            Text(detail)
                                .font(.system(size: 10.8, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .widgetSurface(isDashboard: isDashboard, tone: tone, isTinted: false)
    }

    private var calloutBlock: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tone == .red ? "exclamationmark.triangle.fill" : "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 4) {
                if !block.title.isEmpty {
                    Text(block.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                Text(block.text)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(isDashboard ? 5 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .widgetSurface(isDashboard: true, tone: tone, isTinted: true)
    }

    private var quoteBlock: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(.secondary)
                .frame(width: 3)

            Text(block.text)
                .font(.system(size: isDashboard ? 12 : 11, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(isDashboard ? 6 : 4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .widgetSurface(isDashboard: isDashboard, tone: tone, isTinted: false)
    }

    private var statusPillBlock: some View {
        HStack(spacing: 8) {
            tonePill(block.status.isEmpty ? block.value : block.status)

            if !block.text.isEmpty {
                Text(block.text)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(isDashboard ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
    }

    private var sourceNoteBlock: some View {
        Text(block.text.nilIfBlank ?? block.value)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.tertiary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var sectionBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !block.title.isEmpty {
                Text(block.title)
                    .font(.system(size: isDashboard ? 14 : 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !block.text.isEmpty {
                Text(block.text)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(isDashboard ? 5 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !block.items.isEmpty {
                ForEach(Array(block.items.prefix(5).enumerated()), id: \.offset) { _, item in
                    comparisonRow(item)
                }
            }
        }
        .widgetSurface(isDashboard: isDashboard, tone: tone, isTinted: false)
    }

    private var scoreText: String {
        let home = block.homeScore.isEmpty ? "-" : block.homeScore
        let away = block.awayScore.isEmpty ? "-" : block.awayScore
        return "\(home)-\(away)"
    }

    private func blockTitle(_ value: String) -> some View {
        Text(value)
            .font(.system(size: isDashboard ? 11.5 : 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func teamName(_ value: String) -> some View {
        Text(value.isEmpty ? "Team" : value)
            .font(.system(size: isDashboard ? 13 : 11, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .minimumScaleFactor(0.78)
    }

    private func metricPill(_ item: ResultDisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.label.nilIfBlank ?? item.title.nilIfBlank ?? "Metric")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Text(item.value.nilIfBlank ?? item.detail)
                .font(.system(size: isDashboard ? 13 : 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private func rankedRow(_ item: ResultDisplayItem, fallbackRank: Int) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Text(item.rank.nilIfBlank ?? "\(fallbackRank)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 27, height: 27)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title.nilIfBlank ?? item.label.nilIfBlank ?? item.value)
                    .font(.system(size: isDashboard ? 13.5 : 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let subtitle = item.subtitle.nilIfBlank ?? item.detail.nilIfBlank {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(isDashboard ? 3 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !item.badges.isEmpty || !item.caption.isEmpty {
                    badgeRow(item)
                }
            }

            Spacer(minLength: 8)

            if let value = item.value.nilIfBlank, value != item.title {
                Text(value)
                    .font(.system(size: isDashboard ? 15 : 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                    .frame(minWidth: isDashboard ? 82 : 54, alignment: .trailing)
            }
        }
        .widgetSurface(isDashboard: true, tone: tone, isTinted: false)
    }

    private func comparisonRow(_ item: ResultDisplayItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title.nilIfBlank ?? item.label.nilIfBlank ?? item.value)
                    .font(.system(size: 12.2, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = item.detail.nilIfBlank ?? item.subtitle.nilIfBlank {
                    Text(detail)
                        .font(.system(size: 10.8, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !item.badges.isEmpty || !item.caption.isEmpty {
                    badgeRow(item)
                }
            }

            Spacer(minLength: 8)

            if let value = item.value.nilIfBlank, value != item.title {
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .lineLimit(3)
                    .frame(minWidth: 72, alignment: .trailing)
            }
        }
        .widgetSurface(isDashboard: true, tone: tone, isTinted: false)
    }

    private func tableCard(_ row: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let primary = row.first?.nilIfBlank
            if let primary {
                Text(primary)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                alignment: .leading,
                spacing: 7
            ) {
                ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                    if !(index == 0 && primary != nil) {
                        VStack(alignment: .leading, spacing: 2) {
                            if index < block.headers.count {
                                Text(block.headers[index])
                                    .font(.system(size: 9.8, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Text(cell)
                                .font(.system(size: 10.8, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(isDashboard ? 4 : 2)
                                .fixedSize(horizontal: false, vertical: true)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .widgetSurface(isDashboard: true, tone: tone, isTinted: false)
    }

    private func badgeRow(_ item: ResultDisplayItem) -> some View {
        HStack(spacing: 5) {
            if let caption = item.caption.nilIfBlank {
                smallBadge(caption, subdued: true)
            }
            ForEach(Array(item.badges.prefix(4).enumerated()), id: \.offset) { _, badge in
                smallBadge(badge, subdued: false)
            }
        }
    }

    private func smallBadge(_ value: String, subdued: Bool) -> some View {
        Text(value)
            .font(.system(size: 9.6, weight: .medium))
            .foregroundStyle(subdued ? .tertiary : .secondary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
    }

    private func tonePill(_ value: String) -> some View {
        Text(value.isEmpty ? "Done" : value)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
    }
}

private extension View {
    func widgetSurface(
        isDashboard: Bool,
        tone: ResultDisplayTone,
        isTinted: Bool
    ) -> some View {
        self
            .padding(.horizontal, isDashboard ? 12 : 0)
            .padding(.vertical, isDashboard ? 11 : 0)
    }
}

private extension String {
    var nilIfBlank: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
