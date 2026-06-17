import Foundation

struct ComputerUseGoalState: Equatable {
    let taskType: String
    let constraints: [ComputerUseGoalConstraint]
    let checklist: [String]

    init(taskType: String, constraints: [ComputerUseGoalConstraint]) {
        let cleanedTaskType = taskType
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: "_", options: .regularExpression)
        let cleanedConstraints = constraints.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        self.taskType = cleanedTaskType.isEmpty ? "computer_use" : cleanedTaskType
        self.constraints = cleanedConstraints
        self.checklist = Self.checklist(for: cleanedConstraints)
    }

    init(rawTranscript: String, now: Date = Date(), calendar: Calendar = .current) {
        let instruction = Self.cleanedInstruction(rawTranscript)
        let parsedConstraints = Self.constraints(in: instruction, now: now, calendar: calendar)
        self.taskType = Self.taskType(for: instruction, constraints: parsedConstraints)
        self.constraints = parsedConstraints
        self.checklist = Self.checklist(for: parsedConstraints)
    }

    var summaryLine: String {
        guard !constraints.isEmpty else { return taskType.replacingOccurrences(of: "_", with: " ").capitalized }
        return constraints
            .prefix(3)
            .map { "\($0.name): \($0.value)" }
            .joined(separator: " · ")
    }

    func dictionaryValue(observation: ComputerUseObservation?) -> [String: Any] {
        [
            "task_type": taskType,
            "constraints": constraints.map { constraint in
                constraint.dictionaryValue(observation: observation)
            },
            "checklist": checklist
        ]
    }

    private static func cleanedInstruction(_ value: String) -> String {
        value
            .replacingOccurrences(
                of: #"(?i)\b(?:agent|computer|control|action|act)\s+bubble\b"#,
                with: "",
                options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func taskType(
        for instruction: String,
        constraints: [ComputerUseGoalConstraint]
    ) -> String {
        let lowercased = instruction.lowercased()
        if lowercased.contains("flight") || lowercased.contains("flights") {
            return "flight_search"
        }
        if lowercased.contains("email") || lowercased.contains("mail") {
            return "email"
        }
        if lowercased.contains("calendar") || lowercased.contains("meeting") {
            return "calendar"
        }
        if constraints.contains(where: { $0.name == "date" }) {
            return "scheduled_task"
        }
        return "computer_use"
    }

    private static func constraints(
        in instruction: String,
        now: Date,
        calendar: Calendar
    ) -> [ComputerUseGoalConstraint] {
        var constraints: [ComputerUseGoalConstraint] = []

        if let route = routeConstraint(in: instruction) {
            constraints.append(route.origin)
            constraints.append(route.destination)
        }

        if let date = relativeDateConstraint(in: instruction, now: now, calendar: calendar) {
            constraints.append(date)
        }

        if instruction.lowercased().contains("one way") || instruction.lowercased().contains("one-way") {
            constraints.append(
                ComputerUseGoalConstraint(
                    name: "trip_type",
                    value: "One way",
                    aliases: ["one way", "one-way"],
                    sourceText: "one way"
                )
            )
        }

        return constraints
    }

    private static func routeConstraint(
        in instruction: String
    ) -> (origin: ComputerUseGoalConstraint, destination: ComputerUseGoalConstraint)? {
        let pattern = #"(?i)\bfrom\s+(.+?)\s+to\s+(.+?)(?:\s+(?:for|on|at|by|next|tomorrow|today|with|using)\b|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: instruction,
                range: NSRange(instruction.startIndex..<instruction.endIndex, in: instruction)
              ),
              match.numberOfRanges == 3,
              let fromRange = Range(match.range(at: 1), in: instruction),
              let toRange = Range(match.range(at: 2), in: instruction)
        else {
            return nil
        }

        let origin = cleanedSlot(String(instruction[fromRange]))
        let destination = cleanedSlot(String(instruction[toRange]))
        guard !origin.isEmpty, !destination.isEmpty else { return nil }

        return (
            origin: ComputerUseGoalConstraint(
                name: "origin",
                value: origin,
                aliases: aliases(forPlace: origin),
                sourceText: "from \(origin)"
            ),
            destination: ComputerUseGoalConstraint(
                name: "destination",
                value: destination,
                aliases: aliases(forPlace: destination),
                sourceText: "to \(destination)"
            )
        )
    }

    private static func cleanedSlot(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func aliases(forPlace value: String) -> [String] {
        var aliases = [value]
        let lowercased = value.lowercased()
        if lowercased == "delhi" {
            aliases.append("New Delhi")
        }
        return aliases
    }

    private static func relativeDateConstraint(
        in instruction: String,
        now: Date,
        calendar: Calendar
    ) -> ComputerUseGoalConstraint? {
        let lowercased = instruction.lowercased()
        if lowercased.contains("today") {
            return dateConstraint(for: now, sourceText: "today", calendar: calendar)
        }
        if lowercased.contains("tomorrow"),
           let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
            return dateConstraint(for: tomorrow, sourceText: "tomorrow", calendar: calendar)
        }

        let weekdays: [(token: String, weekday: Int)] = [
            ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4),
            ("thursday", 5), ("friday", 6), ("saturday", 7)
        ]
        for weekday in weekdays where lowercased.contains("next \(weekday.token)") {
            if let date = nextWeekday(weekday.weekday, after: now, calendar: calendar) {
                return dateConstraint(for: date, sourceText: "next \(weekday.token)", calendar: calendar)
            }
        }

        return nil
    }

    private static func nextWeekday(_ targetWeekday: Int, after date: Date, calendar: Calendar) -> Date? {
        let currentWeekday = calendar.component(.weekday, from: date)
        let daysUntilTarget = (targetWeekday - currentWeekday + 7) % 7
        let offset = daysUntilTarget == 0 ? 7 : daysUntilTarget
        return calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date))
    }

    private static func dateConstraint(
        for date: Date,
        sourceText: String,
        calendar: Calendar
    ) -> ComputerUseGoalConstraint {
        let iso = DateFormatter()
        iso.calendar = calendar
        iso.locale = Locale(identifier: "en_US_POSIX")
        iso.dateFormat = "yyyy-MM-dd"

        let short = DateFormatter()
        short.calendar = calendar
        short.locale = Locale(identifier: "en_US_POSIX")
        short.dateFormat = "EEE d MMM"

        let medium = DateFormatter()
        medium.calendar = calendar
        medium.locale = Locale(identifier: "en_US_POSIX")
        medium.dateFormat = "d MMM"

        let commaShort = DateFormatter()
        commaShort.calendar = calendar
        commaShort.locale = Locale(identifier: "en_US_POSIX")
        commaShort.dateFormat = "EEE, d MMM"

        let monthFirst = DateFormatter()
        monthFirst.calendar = calendar
        monthFirst.locale = Locale(identifier: "en_US_POSIX")
        monthFirst.dateFormat = "MMM d"

        let value = iso.string(from: date)
        return ComputerUseGoalConstraint(
            name: "date",
            value: value,
            aliases: [
                value,
                short.string(from: date),
                commaShort.string(from: date),
                medium.string(from: date),
                monthFirst.string(from: date)
            ],
            sourceText: sourceText
        )
    }

    private static func checklist(for constraints: [ComputerUseGoalConstraint]) -> [String] {
        constraints.map { constraint in
            "Verify \(constraint.name) is \(constraint.value) before returning done."
        }
    }
}

struct ComputerUseGoalConstraint: Equatable {
    let name: String
    let value: String
    let aliases: [String]
    let sourceText: String

    func dictionaryValue(observation: ComputerUseObservation?) -> [String: Any] {
        let status = observedStatus(in: observation)
        return [
            "name": name,
            "value": value,
            "aliases": aliases,
            "source_text": sourceText,
            "observation_status": status.name,
            "observed_matches": status.matches,
            "observed_possible_mismatches": status.possibleMismatches
        ]
    }

    private func observedStatus(
        in observation: ComputerUseObservation?
    ) -> (name: String, matches: [String], possibleMismatches: [String]) {
        guard let observation else { return ("unknown", [], []) }

        let visibleTexts = observation.visibleText + observation.controls.flatMap {
            [$0.label, $0.valuePreview ?? ""] + $0.nearbyText
        }
        let matches = visibleTexts.filter { visibleText in
            aliases.contains { alias in
                Self.normalized(visibleText).contains(Self.normalized(alias))
            }
        }

        if !matches.isEmpty {
            return ("visible", Array(matches.prefix(5)), [])
        }

        if name == "date" {
            let mismatches = Self.dateLikeStrings(in: visibleTexts)
            if !mismatches.isEmpty {
                return ("possible_mismatch", [], Array(mismatches.prefix(5)))
            }
        }

        return ("missing", [], [])
    }

    private static func normalized(_ value: String) -> String {
        let scalars = value.lowercased().unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(separator: " ")
            .joined(separator: " ")
    }

    private static func dateLikeStrings(in values: [String]) -> [String] {
        let pattern = #"\b(?:(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),?\s*)?\d{1,2}\s+(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }

        var results: [String] = []
        for value in values {
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            for match in regex.matches(in: value, range: range) {
                guard let swiftRange = Range(match.range, in: value) else { continue }
                let candidate = String(value[swiftRange])
                if !results.contains(candidate) {
                    results.append(candidate)
                }
            }
        }
        return results
    }
}
