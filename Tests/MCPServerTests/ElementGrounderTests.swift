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
// ABOUTME: Tests grounding OCR text inside detected UI element boxes.
// ABOUTME: Verifies grounded controls use box centers and unmatched elements survive.

import CoreGraphics
import HelperLib
import Testing
@testable import mirroir_mcp

@Suite("ElementGrounder")
struct ElementGrounderTests {

    private func text(
        _ value: String, x: Double, top: Double, bottom: Double, width: Double = 20
    ) -> RawTextElement {
        RawTextElement(
            text: value, tapX: x, textTopY: top, textBottomY: bottom,
            bboxWidth: width, confidence: 0.9
        )
    }

    private func box(
        x: Double, top: Double, bottom: Double, width: Double, confidence: Float = 0.6
    ) -> RawTextElement {
        RawTextElement(
            text: CoreMLElementDetector.iconLabel, tapX: x, textTopY: top, textBottomY: bottom,
            bboxWidth: width, confidence: confidence, kind: .elementBox
        )
    }

    @Test("OCR text inside a detected box moves to the box center")
    func labelInsideBoxUsesBoxCenter() {
        let label = text("5", x: 142, top: 517, bottom: 542, width: 14)
        let control = box(x: 141, top: 491, bottom: 566, width: 74)

        let merged = ElementGrounder.merge([label, control])

        #expect(merged.count == 1)
        #expect(merged[0].text == "5")
        #expect(merged[0].kind == .elementBox)
        #expect(merged[0].tapX == 141)
        #expect(abs((merged[0].textTopY + merged[0].textBottomY) / 2 - 528.5) < 0.001)
        #expect(merged[0].bboxWidth == 74)
        #expect(merged[0].confidence == 0.9)
    }

    @Test("Unmatched text and unmatched boxes are preserved")
    func unmatchedElementsSurvive() {
        let inside = text("Send", x: 100, top: 110, bottom: 130)
        let outside = text("Settings", x: 320, top: 400, bottom: 420)
        let withText = box(x: 100, top: 90, bottom: 150, width: 120)
        let empty = box(x: 250, top: 300, bottom: 380, width: 64)

        let merged = ElementGrounder.merge([inside, outside, withText, empty])

        #expect(merged.count == 3)
        #expect(merged.contains { $0.text == "Send" && $0.kind == .elementBox })
        #expect(merged.contains { $0.text == CoreMLElementDetector.iconLabel && $0.tapX == 250 })
        #expect(merged.contains { $0.text == "Settings" && $0.kind == .text && $0.tapX == 320 })
    }

    @Test("Element boxes never receive label offsets")
    func elementBoxesDoNotGetIconOffset() {
        let boxes = [
            text("Calendar", x: 58, top: 517, bottom: 532, width: 54),
            text("Photos", x: 141, top: 517, bottom: 532, width: 42),
            text("Camera", x: 224, top: 517, bottom: 532, width: 40),
        ].map { element in
            RawTextElement(
                text: element.text, tapX: element.tapX, textTopY: element.textTopY,
                textBottomY: element.textBottomY, bboxWidth: element.bboxWidth,
                confidence: element.confidence, kind: .elementBox
            )
        }

        let results = TapPointCalculator.computeTapPoints(
            elements: boxes, windowWidth: 362, windowHeight: 787,
            iconOffsetAllowed: { _, _ in true }
        )

        for result in results {
            #expect(result.tapY == 524.5, "A detected element box is already the target")
        }
    }

    @Test("Composite recognizer grounds OCR against detector boxes")
    func compositeRecognizerGroundsLabels() throws {
        let ocr = StubTextRecognizer()
        ocr.elements = [text("Continue", x: 101, top: 302, bottom: 322)]
        let detector = StubTextRecognizer()
        detector.elements = [box(x: 100, top: 280, bottom: 340, width: 180)]

        let composite = CompositeTextRecognizer(backends: [ocr, detector])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let image = context.makeImage()!

        let results = try composite.recognizeText(
            in: image, windowSize: CGSize(width: 410, height: 898),
            contentBounds: CGRect(x: 0, y: 0, width: 1, height: 1))

        #expect(results.count == 1)
        #expect(results[0].text == "Continue")
        #expect(results[0].kind == .elementBox)
        #expect(results[0].tapX == 100)
        #expect(abs((results[0].textTopY + results[0].textBottomY) / 2 - 310) < 0.001)
    }
}
