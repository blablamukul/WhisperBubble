import SwiftUI

struct ComputerUseDisplaySpecView: View {
    let spec: ComputerUseDisplaySpec

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(spec.blocks.enumerated()), id: \.offset) { _, block in
                ComputerUseDisplayBlockView(
                    block: block,
                    inheritedTone: spec.tone
                )
            }
        }
    }
}

private struct ComputerUseDisplayBlockView: View {
    let block: ComputerUseDisplayBlock
    let inheritedTone: ComputerUseDisplayTone

    private var tone: ComputerUseDisplayTone {
        block.tone == .neutral ? inheritedTone : block.tone
    }

    var body: some View {
        switch block.type {
        case .text:
            textBlock
        case .heroMetric:
            heroMetricBlock
        case .metricGrid:
            metricGridBlock
        case .keyValueList:
            keyValueListBlock
        case .scoreline:
            scorelineBlock
        case .bullets:
            bulletsBlock
        case .table:
            tableBlock
        case .quote:
            quoteBlock
        case .statusPill:
            statusPillBlock
        }
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            Text(block.text)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var heroMetricBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(block.value)
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .foregroundStyle(tone.accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            VStack(alignment: .leading, spacing: 2) {
                Text(block.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !block.caption.isEmpty {
                    Text(block.caption)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 1)
    }

    private var metricGridBlock: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 7),
                GridItem(.flexible(), spacing: 7)
            ],
            alignment: .leading,
            spacing: 7
        ) {
            ForEach(Array(block.items.prefix(6).enumerated()), id: \.offset) { _, item in
                metricPill(item)
            }
        }
    }

    private var keyValueListBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(5).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .frame(width: 86, alignment: .leading)

                    Text(item.value)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .monospacedDigit()

                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var scorelineBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                teamName(block.home)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(scoreText)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(tone.accent)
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
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var bulletsBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            ForEach(Array(block.items.prefix(5).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Circle()
                        .fill(tone.accent.opacity(0.7))
                        .frame(width: 4, height: 4)
                        .offset(y: -1)

                    Text(item.value.isEmpty ? item.label : item.value)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var tableBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !block.title.isEmpty {
                blockTitle(block.title)
            }
            if !block.headers.isEmpty {
                tableRow(block.headers, isHeader: true)
            }
            ForEach(Array(block.rows.prefix(3).enumerated()), id: \.offset) { _, row in
                tableRow(row, isHeader: false)
            }
        }
    }

    private var quoteBlock: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(tone.accent.opacity(0.58))
                .frame(width: 2)

            Text(block.text)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusPillBlock: some View {
        HStack(spacing: 8) {
            tonePill(block.status.isEmpty ? block.value : block.status)

            if !block.text.isEmpty {
                Text(block.text)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)
        }
    }

    private var scoreText: String {
        let home = block.homeScore.isEmpty ? "-" : block.homeScore
        let away = block.awayScore.isEmpty ? "-" : block.awayScore
        return "\(home)-\(away)"
    }

    private func blockTitle(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
    }

    private func teamName(_ value: String) -> some View {
        Text(value.isEmpty ? "Team" : value)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
    }

    private func metricPill(_ item: ComputerUseDisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Text(item.value)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(tone.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func tonePill(_ value: String) -> some View {
        Text(value.isEmpty ? "Done" : value)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tone.accent)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tone.accent.opacity(0.12), in: Capsule(style: .continuous))
    }

    private func tableRow(_ cells: [String], isHeader: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(cells.prefix(4).enumerated()), id: \.offset) { _, cell in
                Text(cell)
                    .font(.system(size: 9.5, weight: isHeader ? .semibold : .regular))
                    .foregroundStyle(isHeader ? .tertiary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private extension ComputerUseDisplayTone {
    var accent: Color {
        switch self {
        case .neutral:
            return .primary.opacity(0.82)
        case .blue, .cool:
            return Color(red: 0.45, green: 0.68, blue: 1.0)
        case .green, .sport:
            return Color(red: 0.45, green: 0.86, blue: 0.58)
        case .amber, .warm:
            return Color(red: 1.0, green: 0.72, blue: 0.34)
        case .red:
            return Color(red: 1.0, green: 0.43, blue: 0.43)
        case .purple:
            return Color(red: 0.78, green: 0.62, blue: 1.0)
        }
    }
}
