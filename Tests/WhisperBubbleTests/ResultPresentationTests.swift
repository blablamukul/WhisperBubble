import XCTest
@testable import WhisperBubble

final class ResultPresentationTests: XCTestCase {
    func testScoreLookupBecomesPersistentAnswer() {
        let result = ResultPresentation.fromAgentDecision(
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
        let result = ResultPresentation.fromAgentDecision(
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
        let result = ResultPresentation.fromAgentDecision(
            preferredKind: .artifact,
            title: "Match Summary",
            summary: "Latest match status.",
            items: [
                ResultItem(label: "Score", value: "2-0"),
                ResultItem(label: "Clock", value: "72'")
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
        let displaySpec = try XCTUnwrap(ResultDisplaySpec.fromJSON([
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

        let result = ResultPresentation.fromAgentDecision(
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

    func testExplicitSubtitleOverridesSourceSubtitle() {
        let result = ResultPresentation(
            kind: .answer,
            title: "Answer",
            subtitle: "2nd question",
            summary: "Herman Melville wrote it.",
            items: [],
            sourceAppName: "Safari",
            displaySpec: nil
        )

        XCTAssertEqual(result.displaySubtitle, "2nd question")
        XCTAssertEqual(result.copyText, "Answer\nHerman Melville wrote it.")
    }

    func testV2RankedListDashboardDecodesAndCopiesReadableRows() throws {
        let displaySpec = try XCTUnwrap(ResultDisplaySpec.fromJSON([
            "version": 2,
            "surface": "result_dashboard",
            "title": "Cheapest Pune to Delhi Flights",
            "subtitle": "Observed after selecting Cheapest",
            "source": "Google Flights",
            "timestamp": "Thu 18 Jun, 3:10 PM",
            "size": "large",
            "tone": "blue",
            "blocks": [
                [
                    "type": "ranked_list",
                    "title": "Best low fares",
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
                        [
                            "rank": "1",
                            "title": "06:20 - 08:30",
                            "subtitle": "IndiGo nonstop, 2h 10m",
                            "value": "INR 4,821",
                            "detail": "Departs Pune early morning; arrives Delhi T1.",
                            "caption": "Cheapest",
                            "badges": ["Nonstop", "Lowest"],
                            "label": "",
                            "tone": "blue"
                        ],
                        [
                            "rank": "2",
                            "title": "11:45 - 14:05",
                            "subtitle": "Air India nonstop, 2h 20m",
                            "value": "INR 5,120",
                            "detail": "",
                            "caption": "",
                            "badges": ["Nonstop"],
                            "label": "",
                            "tone": "neutral"
                        ]
                    ],
                    "headers": [],
                    "rows": []
                ]
            ]
        ]))

        XCTAssertTrue(displaySpec.isDashboard)
        XCTAssertEqual(displaySpec.size, .large)
        XCTAssertEqual(displaySpec.source, "Google Flights")
        XCTAssertEqual(displaySpec.blocks.first?.type, .rankedList)
        XCTAssertEqual(displaySpec.blocks.first?.items.first?.badges, ["Nonstop", "Lowest"])
        XCTAssertGreaterThan(displaySpec.layoutUnits, 20)
        XCTAssertTrue(displaySpec.copyText.contains("1. 06:20 - 08:30 - IndiGo nonstop, 2h 10m - INR 4,821"))
        XCTAssertTrue(displaySpec.copyText.contains("Source: Google Flights"))
    }

    func testDuplicateTableHeaderRowIsDropped() throws {
        let displaySpec = try XCTUnwrap(ResultDisplaySpec.fromJSON([
            "version": 2,
            "surface": "result_dashboard",
            "title": "Flight Options",
            "subtitle": "",
            "source": "",
            "timestamp": "",
            "size": "standard",
            "tone": "blue",
            "blocks": [
                [
                    "type": "table",
                    "title": "Raw options",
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
                    "items": [],
                    "headers": ["Time", "Airline", "Price"],
                    "rows": [
                        ["Time", "Airline", "Price"],
                        ["06:20 - 08:30", "IndiGo", "INR 4,821"],
                        ["11:45 - 14:05", "Air India", "INR 5,120"]
                    ]
                ]
            ]
        ]))

        let table = try XCTUnwrap(displaySpec.blocks.first)
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows.first, ["06:20 - 08:30", "IndiGo", "INR 4,821"])
        XCTAssertFalse(displaySpec.copyText.contains("Time | Airline | Price\nTime | Airline | Price"))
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

    func testAgentDecisionDecodesV2DisplaySpec() throws {
        let decision = try ComputerUseAgentDecision.decodeJSON(
            """
            {
              "status": "done",
              "actions": [],
              "summary": "Found readable results.",
              "question": "",
              "reason": "Cheapest filter was selected and results were visible.",
              "result_kind": "artifact",
              "result_title": "",
              "result_items": [],
              "display_spec": {
                "version": 2,
                "surface": "result_dashboard",
                "title": "Cheapest options",
                "subtitle": "Cheapest selected",
                "source": "Google Flights",
                "timestamp": "Observed now",
                "size": "standard",
                "tone": "blue",
                "blocks": [
                  {
                    "type": "ranked_list",
                    "title": "Lowest fares",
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
                      {
                        "label": "",
                        "value": "INR 4,821",
                        "detail": "Nonstop, 2h 10m",
                        "tone": "neutral",
                        "title": "06:20 - 08:30",
                        "subtitle": "IndiGo",
                        "caption": "Cheapest",
                        "rank": "1",
                        "badges": ["Nonstop"]
                      }
                    ],
                    "headers": [],
                    "rows": []
                  }
                ]
              }
            }
            """
        )

        XCTAssertEqual(decision.displaySpec?.version, 2)
        XCTAssertEqual(decision.displaySpec?.surface, "result_dashboard")
        XCTAssertEqual(decision.displaySpec?.blocks.first?.type, .rankedList)
        XCTAssertEqual(decision.displaySpec?.blocks.first?.items.first?.rank, "1")
    }
}
