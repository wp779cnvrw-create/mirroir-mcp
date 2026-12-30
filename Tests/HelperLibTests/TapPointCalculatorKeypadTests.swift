/*
 * Copyright 2026 Async-IO.org
 *
 * Licensed under the Apache License, Version 2.0 (the "License"); you may not
 * use this file except in compliance with the License. You may obtain a copy of
 * the License at
 *
 * http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
 * WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
 * License for the specific language governing permissions and limitations under
 * the License.
 */
// ABOUTME: Regression tests for numeric keypad rows that look like Home Screen icon grids.
// ABOUTME: Ensures calculator keys keep their own text center instead of shifting into the row above.

import Testing
@testable import HelperLib

@Suite("TapPointCalculator keypad grounding")
struct TapPointCalculatorKeypadTests {

    private func element(
        _ text: String, x: Double, top: Double, bottom: Double,
        width: Double = 50
    ) -> RawTextElement {
        RawTextElement(
            text: text, tapX: x, textTopY: top, textBottomY: bottom,
            bboxWidth: width, confidence: 1.0
        )
    }

    /// The Calculator layout that exposed the bug: the row of `4`, `5`, `6`
    /// sits 55pt below the previous row, so the geometry-only heuristic
    /// classified it as an icon row and shifted it 30pt into `7`, `8`, `9`.
    @Test("numeric keypad rows keep their text centers")
    func numericKeypadRowsKeepTextCenters() {
        let elements = [
            element("AC", x: 58, top: 340, bottom: 360, width: 45),
            element("%", x: 141, top: 340, bottom: 360, width: 30),
            element("delete", x: 224, top: 340, bottom: 360, width: 45),
            element("7", x: 58, top: 438, bottom: 462, width: 14),
            element("8", x: 141, top: 438, bottom: 462, width: 14),
            element("9", x: 224, top: 438, bottom: 462, width: 14),
            element("4", x: 58, top: 517, bottom: 542, width: 14),
            element("5", x: 141, top: 517, bottom: 542, width: 14),
            element("6", x: 224, top: 517, bottom: 542, width: 14),
        ]

        let results = TapPointCalculator.computeTapPoints(
            elements: elements, windowWidth: 362, windowHeight: 787
        )

        let keypad = results.filter { ["4", "5", "6", "7", "8", "9"].contains($0.text) }
        #expect(keypad.count == 6)
        for key in keypad {
            let expectedCenter = (key.text == "4" || key.text == "5" || key.text == "6")
                ? 529.5 : 450.0
            #expect(abs(key.tapY - expectedCenter) < 0.001,
                    "\(key.text) should tap its own center, not the row above")
        }
    }

    @Test("word-like icon rows still require visual evidence when a probe is supplied")
    func visualProbeVetoesIconOffset() {
        let elements = [
            element("Calendar", x: 58, top: 517, bottom: 532, width: 54),
            element("Photos", x: 141, top: 517, bottom: 532, width: 42),
            element("Camera", x: 224, top: 517, bottom: 532, width: 40),
        ]

        let withoutVeto = TapPointCalculator.computeTapPoints(
            elements: elements, windowWidth: 362, windowHeight: 787,
            iconOffsetAllowed: { _, _ in true }
        )
        let withVeto = TapPointCalculator.computeTapPoints(
            elements: elements, windowWidth: 362, windowHeight: 787,
            iconOffsetAllowed: { _, _ in false }
        )

        for element in withoutVeto {
            #expect(element.tapY == 487.0, "Confirmed icons keep the upward offset")
        }
        for element in withVeto {
            #expect(element.tapY == 524.5, "A veto keeps the text center")
        }
    }
}
