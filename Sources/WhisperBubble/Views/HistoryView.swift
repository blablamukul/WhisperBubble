import SwiftUI

struct HistoryView: View {
    @ObservedObject var model: WhisperBubbleModel

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider()

            if model.historyEntries.isEmpty {
                ContentUnavailableView(
                    "No History",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Recent dictations and failed inserts will appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.historyEntries) { entry in
                    HistoryRow(
                        entry: entry,
                        onCopy: { model.copyHistoryEntry(entry) },
                        onReinsert: { model.reinsertHistoryEntry(entry) }
                    )
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .onAppear {
            model.historyEntries = DictationHistoryStore.shared.loadEntries()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("History")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(model.historyEntries.count) recent items")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                model.clearHistory()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(model.historyEntries.isEmpty)
            .help("Clear All")
        }
    }
}

private struct HistoryRow: View {
    let entry: DictationHistoryEntry
    let onCopy: () -> Void
    let onReinsert: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: iconName)
                    .foregroundStyle(iconStyle)
                    .frame(width: 18)

                Text(entry.finalText)
                    .font(.system(size: 13))
                    .lineLimit(2)

                Spacer(minLength: 10)

                Text(timeText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                if let app = entry.targetAppName, !app.isEmpty {
                    Label(app, systemImage: "app")
                }

                Text(entry.actionLabel)

                Text(entry.outcome.rawValue.capitalized)
                    .foregroundStyle(iconStyle)

                Spacer()

                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy")

                Button(action: onReinsert) {
                    Image(systemName: "arrow.uturn.forward")
                }
                .buttonStyle(.borderless)
                .help("Re-insert")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)

            if let raw = entry.rawTranscript, !raw.isEmpty {
                Text(raw)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 6)
    }

    private var iconName: String {
        switch entry.outcome {
        case .inserted:
            "checkmark.circle.fill"
        case .copied:
            "doc.on.clipboard"
        case .failed:
            "exclamationmark.triangle.fill"
        case .cancelled:
            "xmark.circle"
        }
    }

    private var iconStyle: Color {
        switch entry.outcome {
        case .inserted:
            .green
        case .copied:
            .blue
        case .failed:
            .orange
        case .cancelled:
            .secondary
        }
    }

    private var timeText: String {
        Self.formatter.string(from: entry.timestamp)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
}
