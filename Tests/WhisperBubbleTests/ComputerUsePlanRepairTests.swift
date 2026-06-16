import XCTest
@testable import WhisperBubble

final class ComputerUsePlanRepairTests: XCTestCase {
    func testRepairsDropdownClickAndUntargetedTypeIntoSelectAction() {
        let steps = [
            step(action: "click", controlID: 28, label: "State dropdown (Select State)"),
            step(action: "type", controlID: 0, label: "Choose Alabama", value: "Alabama")
        ]

        let repaired = ComputerUsePlanRepair.repairedSteps(
            for: steps,
            rawTranscript: "Select Alabama from state dropdown, computer bubble.",
            visibleControls: formControls()
        )

        XCTAssertEqual(repaired, [
            step(action: "select", controlID: 28, label: "Select State", value: "Alabama")
        ])
    }

    func testRepairsUntargetedTypeIntoNamedField() {
        let repaired = ComputerUsePlanRepair.repairedSteps(
            for: [
                step(action: "type", controlID: 0, label: "Type into focused field", value: "Google")
            ],
            rawTranscript: "Focus on company and write Google. computer bubble",
            visibleControls: companyControls()
        )

        XCTAssertEqual(repaired, [
            step(action: "type", controlID: 27, label: "Company", value: "Google")
        ])
    }

    func testRepairsWrongHiddenDropdownTarget() {
        let repaired = ComputerUsePlanRepair.repairedSteps(
            for: [
                step(action: "click", controlID: 55, label: "Open state dropdown (Select Account Type)")
            ],
            rawTranscript: "Open state dropdown bubble.",
            visibleControls: formControls()
        )

        XCTAssertEqual(repaired, [
            step(action: "click", controlID: 28, label: "Select State")
        ])
    }

    func testKeepsGlobalScrollUntargeted() {
        let steps = [
            step(action: "scroll", direction: "down")
        ]

        let repaired = ComputerUsePlanRepair.repairedSteps(
            for: steps,
            rawTranscript: "scroll down computer bubble",
            visibleControls: formControls()
        )

        XCTAssertEqual(repaired, steps)
    }

    func testRepairsBareSelectDropdownIntoClick() {
        let repaired = ComputerUsePlanRepair.repairedSteps(
            for: [
                step(action: "select", controlID: 0, label: "Credit Card Type", value: "")
            ],
            rawTranscript: "select credit card type dropdown computer bubble",
            visibleControls: [
                control(
                    id: 31,
                    label: "Credit Card Type",
                    role: "AXPopUpButton",
                    valuePreview: "Select card type",
                    frame: "x:555 y:307 w:201 h:27",
                    nearbyText: ["Credit Card Type"],
                    actions: ["AXPress", "AXShowMenu"]
                )
            ]
        )

        XCTAssertEqual(repaired, [
            step(action: "click", controlID: 31, label: "Credit Card Type")
        ])
    }

    private func formControls() -> [ComputerUseControlDescriptor] {
        [
            control(
                id: 27,
                label: "AXTextField",
                role: "AXTextField",
                frame: "x:555 y:360 w:209 h:33",
                nearbyText: ["Address 2", "Last Name"]
            ),
            control(
                id: 28,
                label: "Select State",
                role: "AXPopUpButton",
                valuePreview: "Select State",
                frame: "x:555 y:307 w:201 h:27",
                nearbyText: ["State", "Address 2"],
                actions: ["AXPress", "AXShowMenu"]
            ),
            control(
                id: 55,
                label: "Select Account Type",
                role: "AXPopUpButton",
                valuePreview: "Select Account Type",
                frame: "x:555 y:96 w:154 h:0",
                nearbyText: ["Verify Your Password", "Account Type"],
                actions: ["AXPress", "AXShowMenu"]
            )
        ]
    }

    private func companyControls() -> [ComputerUseControlDescriptor] {
        [
            control(
                id: 26,
                label: "AXTextField",
                role: "AXTextField",
                frame: "x:409 y:340 w:171 h:33",
                nearbyText: ["Full Name", "Company", "Middle Initial", "Last Name"]
            ),
            control(
                id: 27,
                label: "AXTextField",
                role: "AXTextField",
                frame: "x:409 y:303 w:171 h:33",
                nearbyText: ["Company", "Position", "Last Name", "Full Name"]
            ),
            control(
                id: 28,
                label: "AXTextField",
                role: "AXTextField",
                frame: "x:409 y:266 w:171 h:33",
                nearbyText: ["Position", "Address Line 1", "Full Name", "Company"]
            )
        ]
    }

    private func control(
        id: Int,
        label: String,
        role: String,
        valuePreview: String? = nil,
        frame: String,
        nearbyText: [String],
        isSettable: Bool = true,
        actions: [String] = ["AXPress", "AXShowMenu", "AXScrollToVisible"]
    ) -> ComputerUseControlDescriptor {
        ComputerUseControlDescriptor(
            id: id,
            label: label,
            role: role,
            valuePreview: valuePreview,
            frameDescription: frame,
            nearbyText: nearbyText,
            isSettable: isSettable,
            actions: actions
        )
    }

    private func step(
        action: String,
        controlID: Int = 0,
        label: String = "",
        value: String = "",
        key: String = "",
        direction: String = ""
    ) -> ComputerUseStep {
        ComputerUseStep(
            action: action,
            controlID: controlID,
            label: label,
            value: value,
            key: key,
            direction: direction
        )
    }
}
