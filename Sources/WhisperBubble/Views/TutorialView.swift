import SwiftUI

struct TutorialView: View {
    @ObservedObject var model: WhisperBubbleModel

    var body: some View {
        let page = TutorialPage.pages[
            min(max(model.tutorialPageIndex, 0), TutorialPage.pages.count - 1)
        ]

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: page.iconName)
                    .font(.system(size: 22, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)
                    .frame(width: 42, height: 42)
                    .background(.thinMaterial, in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text(page.title)
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(page.subtitle)
                        .font(.system(size: 13, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(page.examples, id: \.self) { example in
                    HStack(spacing: 8) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 15)
                        Text(example)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.leading, 2)

            HStack(spacing: 8) {
                pageDots

                Spacer(minLength: 0)

                Button("Skip") {
                    model.dismissTutorial()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(model.tutorialPageIndex == TutorialPage.pages.count - 1 ? "Done" : "Next") {
                    model.advanceTutorial()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(18)
        .frame(width: 420)
        .animation(.easeInOut(duration: 0.18), value: model.tutorialPageIndex)
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(TutorialPage.pages.indices, id: \.self) { index in
                Capsule(style: .continuous)
                    .fill(index == model.tutorialPageIndex ? Color.primary : Color.secondary.opacity(0.32))
                    .frame(width: index == model.tutorialPageIndex ? 16 : 5, height: 5)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.tutorialPageIndex)
    }
}
