import XCTest
@testable import WhisperBubble

final class ComputerUseResultPresentationTests: XCTestCase {
    func testScoreLookupBecomesPersistentAnswer() {
        let result = ComputerUseResultPresentation.fromAgentDecision(
            preferredKind: .none,
            title: "",
            summary: "Portugal lead DR Congo 2-0.",
            items: [],
            displaySpec: nil,
            goal: "latest portugal vs DR congo scores computer bubble",
            appName: "Google Chrome"
        )

        XCTAssertEqual(result.kind, .answer)
        XCTAssertTrue(result.isPersistent)
        XCTAssertEqual(result.displayTitle, "latest portugal vs DR congo scores")
    }

    func testSimpleDoneStaysTransientConfirmation() {
        let result = ComputerUseResultPresentation.fromAgentDecision(
            preferredKind: .none,
            title: "",
            summary: "Selected India.",
            items: [],
            displaySpec: nil,
            goal: "select India from country computer bubble",
            appName: "Safari"
        )

        XCTAssertEqual(result.kind, .confirmation)
        XCTAssertFalse(result.isPersistent)
    }

    func testExplicitArtifactPreservesItemsForCopyText() {
        let result = ComputerUseResultPresentation.fromAgentDecision(
            preferredKind: .artifact,
            title: "Match Summary",
            summary: "Latest match status.",
            items: [
                ComputerUseResultItem(label: "Score", value: "2-0"),
                ComputerUseResultItem(label: "Clock", value: "72'")
            ],
            displaySpec: nil,
            goal: "find match summary computer bubble",
            appName: "Chrome"
        )

        XCTAssertTrue(result.isPersistent)
        XCTAssertEqual(result.visibleItems.count, 2)
        XCTAssertTrue(result.copyText.contains("Score: 2-0"))
    }

    func testDisplaySpecMakesResultPersistentAndDrivesCopyText() throws {
        let displaySpec = try XCTUnwrap(ComputerUseDisplaySpec.fromJSON([
            "version": 1,
            "surface": "result_card",
            "title": "Weather in New Delhi",
            "subtitle": "Thursday 3:00 PM",
            "tone": "warm",
            "blocks": [
                [
                    "type": "hero_metric",
                    "title": "",
                    "text": "",
                    "value": "39°C",
                    "label": "Mostly sunny",
                    "caption": "Updated 3:00 PM",
                    "status": "",
                    "home": "",
                    "home_score": "",
                    "away": "",
                    "away_score": "",
                    "tone": "warm",
                    "items": [],
                    "headers": [],
                    "rows": []
                ],
                [
                    "type": "metric_grid",
                    "title": "",
                    "text": "",
                    "value": "",
                    "label": "",
                    "caption": "",
                    "status": "",
                    "home": "",
                    "home_score": "",
                    "away": "",
                    "away_score": "",
                    "tone": "neutral",
                    "items": [
                        ["label": "Humidity", "value": "32%", "detail": "", "tone": "neutral"],
                        ["label": "Wind", "value": "14 km/h", "detail": "", "tone": "neutral"]
                    ],
                    "headers": [],
                    "rows": []
                ]
            ]
        ]))

        let result = ComputerUseResultPresentation.fromAgentDecision(
            preferredKind: .none,
            title: "",
            summary: "New Delhi weather is 39°C and mostly sunny.",
            items: [],
            displaySpec: displaySpec,
            goal: "weather in New Delhi computer bubble",
            appName: "Google Chrome"
        )

        XCTAssertTrue(result.isPersistent)
        XCTAssertEqual(result.displayTitle, "Weather in New Delhi")
        XCTAssertEqual(result.displaySubtitle, "Thursday 3:00 PM")
        XCTAssertTrue(result.copyText.contains("39°C - Mostly sunny"))
        XCTAssertGreaterThan(result.layoutUnits, 6)
    }

    func testAgentDecisionDecodesDisplaySpec() throws {
        let decision = try ComputerUseAgentDecision.decodeJSON(
            """
            {
              "status": "done",
              "actions": [],
              "summary": "Portugal vs DR Congo finished 1-1.",
              "question": "",
              "reason": "",
              "result_kind": "answer",
              "result_title": "",
              "result_items": [],
              "display_spec": {
                "version": 1,
                "surface": "result_card",
                "title": "Portugal vs DR Congo",
                "subtitle": "Full-time",
                "tone": "sport",
                "blocks": [
                  {
                    "type": "scoreline",
                    "title": "",
                    "text": "",
                    "value": "",
                    "label": "",
                    "caption": "João Neves 6'; Yoane Wissa 45+5'",
                    "status": "Full-time",
                    "home": "Portugal",
                    "home_score": "1",
                    "away": "DR Congo",
                    "away_score": "1",
                    "tone": "sport",
                    "items": [],
                    "headers": [],
                    "rows": []
                  }
                ]
              }
            }
            """
        )

        XCTAssertEqual(decision.kind, .done)
        XCTAssertEqual(decision.displaySpec?.blocks.first?.type, .scoreline)
        XCTAssertEqual(decision.displaySpec?.title, "Portugal vs DR Congo")
    }
}
