import XCTest
@testable import WhisperBubble

final class FormFillResolverTests: XCTestCase {
    func testPreservesValidExplicitFieldID() {
        let resolved = FormFillResolver.resolve(
            [
                FormFillAssignment(fieldID: 2, label: "Email", value: "mukul@example.com")
            ],
            candidates: [
                Self.candidate(id: 1, label: "Name"),
                Self.candidate(id: 2, label: "Email Address")
            ]
        )

        XCTAssertEqual(resolved.first?.fieldID, 2)
    }

    func testMapsSpokenLabelToBestVisibleCandidate() {
        let resolved = FormFillResolver.resolve(
            [
                FormFillAssignment(fieldID: 0, label: "email", value: "mukul@example.com")
            ],
            candidates: [
                Self.candidate(id: 1, label: "Full name"),
                Self.candidate(id: 2, label: "Email Address", associatedLabels: ["Work email"])
            ]
        )

        XCTAssertEqual(resolved.first?.fieldID, 2)
    }

    func testAmbiguousEqualScoresRemainUnmapped() {
        let resolved = FormFillResolver.resolve(
            [
                FormFillAssignment(fieldID: 0, label: "name", value: "Mukul")
            ],
            candidates: [
                Self.candidate(id: 1, label: "First name"),
                Self.candidate(id: 2, label: "Last name")
            ]
        )

        XCTAssertEqual(resolved.first?.fieldID, 0)
    }

    func testUnfillableCandidateIsNotUsed() {
        let resolved = FormFillResolver.resolve(
            [
                FormFillAssignment(fieldID: 9, label: "Email", value: "mukul@example.com")
            ],
            candidates: [
                Self.candidate(id: 9, label: "Email", role: "AXStaticText", isSettable: false)
            ]
        )

        XCTAssertEqual(resolved.first?.fieldID, 0)
    }

    func testEmailNormalizationHandlesSpokenVariants() {
        XCTAssertEqual(FormFillResolver.normalizedTokens("e mail address"), Set(["email", "address"]))
        XCTAssertEqual(FormFillResolver.normalizedTokens("e-mail field"), Set(["email"]))
    }

    private static func candidate(
        id: Int,
        label: String,
        role: String = "AXTextField",
        valuePreview: String? = nil,
        associatedLabels: [String] = [],
        isSettable: Bool = true
    ) -> FormFillCandidate {
        FormFillCandidate(
            id: id,
            label: label,
            role: role,
            valuePreview: valuePreview,
            associatedLabels: associatedLabels,
            isSettable: isSettable
        )
    }
}
