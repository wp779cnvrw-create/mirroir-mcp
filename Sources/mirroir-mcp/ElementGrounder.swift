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
// ABOUTME: Grounds OCR text labels inside detected element boxes so taps land on the control center.
// ABOUTME: Keeps unmatched OCR text and unmatched element boxes intact.

import CoreGraphics
import Foundation
import HelperLib

/// Merges OCR text with detector boxes from the same frame.
///
/// Vision reports the glyph box, while a UI detector reports the button or
/// icon box around it. When a text center falls inside a detected box, the
/// grounded element carries the text label at the box center. Elements the
/// detector missed stay as OCR labels, and boxes with no readable text stay
/// as generic `icon` targets.
enum ElementGrounder {
    /// Extra points around a detected box that still count as containment,
    /// absorbing a small OCR/detector box disagreement.
    static let containmentPaddingPoints = 3.0

    /// Merge `elements` into one grounded list. A list without element boxes
    /// is returned unchanged in its original order.
    static func merge(_ elements: [RawTextElement]) -> [RawTextElement] {
        let boxes = elements.filter { $0.kind == .elementBox }
        guard !boxes.isEmpty else { return elements }
        let labels = elements.filter { $0.kind == .text }
        guard !labels.isEmpty else { return elements }

        var labelsByBox = [[RawTextElement]](repeating: [], count: boxes.count)
        var assignedLabel = Set<Int>()

        for (labelIndex, label) in labels.enumerated() {
            let center = CGPoint(x: label.tapX, y: (label.textTopY + label.textBottomY) / 2.0)
            let candidates = boxes.indices.filter { index in
                bounds(of: boxes[index])
                    .insetBy(dx: -containmentPaddingPoints, dy: -containmentPaddingPoints)
                    .contains(center)
            }
            guard let boxIndex = candidates.min(by: { area(of: boxes[$0]) < area(of: boxes[$1]) }) else {
                continue
            }
            labelsByBox[boxIndex].append(label)
            assignedLabel.insert(labelIndex)
        }

        var merged: [RawTextElement] = []
        for (boxIndex, box) in boxes.enumerated() {
            let labelsInBox = labelsByBox[boxIndex].sorted {
                $0.textTopY != $1.textTopY ? $0.textTopY < $1.textTopY : $0.tapX < $1.tapX
            }
            guard !labelsInBox.isEmpty else {
                merged.append(box)
                continue
            }
            let text = labelsInBox.map(\.text).joined(separator: " ")
            let confidence = max(box.confidence, labelsInBox.map(\.confidence).max() ?? 0)
            let centerY = (box.textTopY + box.textBottomY) / 2.0
            merged.append(RawTextElement(
                text: text, tapX: box.tapX,
                textTopY: centerY, textBottomY: centerY,
                bboxWidth: box.bboxWidth, confidence: confidence,
                kind: .elementBox
            ))
        }

        for (labelIndex, label) in labels.enumerated() where !assignedLabel.contains(labelIndex) {
            merged.append(label)
        }
        return merged
    }

    private static func bounds(of element: RawTextElement) -> CGRect {
        CGRect(
            x: element.tapX - element.bboxWidth / 2.0,
            y: element.textTopY,
            width: element.bboxWidth,
            height: max(element.textBottomY - element.textTopY, 1.0)
        )
    }

    private static func area(of element: RawTextElement) -> Double {
        let rect = bounds(of: element)
        return rect.width * rect.height
    }
}
