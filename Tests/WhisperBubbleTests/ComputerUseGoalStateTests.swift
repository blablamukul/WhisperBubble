import XCTest
@testable import WhisperBubble

final class ComputerUseGoalStateTests: XCTestCase {
    func testParsesFlightRouteAndNextFriday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 16)))

        let state = ComputerUseGoalState(
            rawTranscript: "Book a flight from Pune to Delhi for next Friday agent bubble",
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(state.taskType, "flight_search")
        XCTAssertTrue(state.constraints.contains {
            $0.name == "origin" && $0.value == "Pune"
        })
        XCTAssertTrue(state.constraints.contains {
            $0.name == "destination" && $0.aliases.contains("New Delhi")
        })
        XCTAssertTrue(state.constraints.contains {
            $0.name == "date" && $0.value == "2026-06-19" && $0.aliases.contains("Fri 19 Jun")
        })
    }

    func testGoalStateReportsVisibleAndPossibleMismatchedConstraints() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 16)))
        let state = ComputerUseGoalState(
            rawTranscript: "Book a flight from Pune to Delhi for next Friday agent bubble",
            now: now,
            calendar: calendar
        )
        let observation = ComputerUseObservation(
            turnIndex: 0,
            capturedAt: now,
            appName: "Chrome",
            bundleIdentifier: "com.google.Chrome",
            windowTitle: "Flights",
            focusedElementID: nil,
            controls: [],
            nodes: [],
            visibleText: ["Pune (PNQ)", "New Delhi (DEL)", "Sat 27 Jun"],
            screenshot: nil,
            diff: .empty
        )

        let dictionary = state.dictionaryValue(observation: observation)
        let constraints = try XCTUnwrap(dictionary["constraints"] as? [[String: Any]])
        let origin = try XCTUnwrap(constraints.first { $0["name"] as? String == "origin" })
        let date = try XCTUnwrap(constraints.first { $0["name"] as? String == "date" })

        XCTAssertEqual(origin["observation_status"] as? String, "visible")
        XCTAssertEqual(date["observation_status"] as? String, "possible_mismatch")
        XCTAssertEqual(date["observed_possible_mismatches"] as? [String], ["Sat 27 Jun"])
    }
}
