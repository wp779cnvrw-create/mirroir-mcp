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
// ABOUTME: Unit tests for OmniParser CoreML detector geometry, stride-aware decoding, and NMS.
// ABOUTME: Avoids requiring the external model file while exercising every pure stage.

import CoreGraphics
import CoreML
import Foundation
import HelperLib
import Testing
@testable import mirroir_mcp

@Suite("OmniParserElementDetector")
struct OmniParserElementDetectorTests {

    @Test("Letterboxing fits a portrait frame into 640 square with horizontal padding")
    func letterboxPortrait() {
        let letterbox = OmniParserElementDetector.letterbox(forWidth: 434, height: 944)

        #expect(abs(letterbox.scale - 640.0 / 944.0) < 0.001)
        #expect(letterbox.height == 640)
        #expect(letterbox.width == 294)
        #expect(letterbox.padY == 0)
        #expect(letterbox.padX == 173)
    }

    @Test("Detector box converts to Vision normalized bottom-left coordinates")
    func visionBoxMapping() {
        let bbox = OmniParserElementDetector.visionBoundingBox(
            for: CGRect(x: 100, y: 200, width: 200, height: 100),
            imageWidth: 400, imageHeight: 800
        )

        #expect(abs(bbox.minX - 0.25) < 0.001)
        #expect(abs(bbox.minY - 0.625) < 0.001)
        #expect(abs(bbox.width - 0.5) < 0.001)
        #expect(abs(bbox.height - 0.125) < 0.001)
    }

    @Test("Greedy NMS suppresses overlapping boxes and keeps separate ones")
    func nmsSuppressesOverlaps() {
        let overlapping = [
            OmniParserElementDetector.Detection(
                rect: CGRect(x: 0, y: 0, width: 100, height: 100), score: 0.9),
            OmniParserElementDetector.Detection(
                rect: CGRect(x: 10, y: 10, width: 100, height: 100), score: 0.8),
        ]
        let separate = OmniParserElementDetector.Detection(
            rect: CGRect(x: 200, y: 200, width: 50, height: 50), score: 0.7)

        let kept = OmniParserElementDetector.nonMaximumSuppression(
            overlapping + [separate], iouThreshold: 0.1, maxCount: 300)

        #expect(kept.count == 2)
        #expect(kept[0].score == 0.9)
        #expect(kept[1].rect == separate.rect)
    }

    @Test("Decode addresses padded MLMultiArray strides and recovers the anchor")
    func decodeUsesPaddedStrides() throws {
        let predictions = try MLMultiArray(
            shape: [1, 5, 420, 20], dataType: .float16)
        let columns = predictions.shape[3].intValue
        let strides = predictions.strides.map(\.intValue)
        let values = predictions.dataPointer.assumingMemoryBound(to: Float16.self)

        func address(channel: Int, anchor: Int) -> Int {
            let row = anchor / columns
            let column = anchor % columns
            return channel * strides[1] + row * strides[2] + column * strides[3]
        }
        // Zero-initialize every logical value so no unrelated anchor passes.
        for channel in 0..<5 {
            for anchor in 0..<(420 * 20) {
                values[address(channel: channel, anchor: anchor)] = 0
            }
        }

        // Stride-8 anchor at grid (10, 20), which is anchor 1,610.
        let anchor = 20 * 80 + 10
        values[address(channel: 0, anchor: anchor)] = Float16(5.0)
        for channel in 1...4 {
            values[address(channel: channel, anchor: anchor)] = Float16(1.0)
        }

        let letterbox = OmniParserElementDetector.Letterbox(
            scale: 1, width: 640, height: 640, padX: 0, padY: 0)
        let detections = OmniParserElementDetector.decode(
            predictions: predictions, letterbox: letterbox, confidenceThreshold: 0.9)

        #expect(detections.count == 1)
        guard let detection = detections.first else { return }
        #expect(abs(detection.rect.origin.x - 76) < 0.01)
        #expect(abs(detection.rect.origin.y - 156) < 0.01)
        #expect(abs(detection.rect.width - 16) < 0.01)
        #expect(abs(detection.rect.height - 16) < 0.01)
        #expect(detection.score > 0.99)
    }

    @Test("A missing model URL does not construct an OmniParser detector")
    func missingModelReturnsNil() {
        let detector = OmniParserElementDetector(
            modelURL: URL(fileURLWithPath: "/tmp/no-such-omni-model.mlmodelc"),
            confidenceThreshold: 0.3)

        #expect(detector == nil)
    }
}
