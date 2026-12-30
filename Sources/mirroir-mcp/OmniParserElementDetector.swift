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
// ABOUTME: CoreML backend for the raw-output OmniParser v2 YOLOv9 element detector.
// ABOUTME: Letterboxes the screenshot, decodes anchors with MLMultiArray strides, applies NMS, and emits element boxes.

import CoreGraphics
import CoreML
import Foundation
import HelperLib

/// Runs Microsoft's OmniParser v2 `icon_detect` CoreML detector directly.
///
/// Unlike a standard object-detection CoreML model usable through
/// `VNCoreMLRequest`, the converted OmniParser detector exposes raw YOLO
/// anchors shaped `[1, 5, 420, 20]` (channel-first, five values per anchor)
/// and a multifunction `detect_640` entry point. This adapter owns the
/// letterbox preprocessing and YOLO postprocessing.
final class OmniParserElementDetector: TextRecognizing, @unchecked Sendable {
    /// The detector function used from the multifunction CoreML package.
    static let modelFunctionName = "detect_640"
    /// Square detector input side in pixels.
    static let inputSide = 640
    /// Feature-map strides of the YOLOv9 detector.
    static let anchorStrides = [8, 16, 32]
    /// Letterbox fill value used by the OmniParser detector.
    static let letterboxPadding: UInt8 = 114
    /// NMS IoU threshold from the detector's runtime contract.
    static let nmsIoUThreshold = 0.1
    /// Maximum detections kept from one frame.
    static let maxDetections = 300

    /// A detected box in original image pixel coordinates.
    struct Detection: Equatable, Sendable {
        let rect: CGRect
        let score: Float
    }

    /// Geometry of the square detector input for one screenshot.
    struct Letterbox: Equatable, Sendable {
        let scale: Double
        let width: Int
        let height: Int
        let padX: Int
        let padY: Int
    }

    private let model: MLModel
    private let confidenceThreshold: Float
    private let lock = NSLock()

    /// Create the detector when `modelURL` is an OmniParser `detect_640`
    /// CoreML model. Returns nil for other models so the caller can use the
    /// standard `VNCoreMLRequest` detector instead.
    init?(modelURL: URL, confidenceThreshold: Double) {
        guard #available(macOS 15.0, *) else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        configuration.functionName = Self.modelFunctionName
        guard let model = try? MLModel(contentsOf: modelURL, configuration: configuration),
              let output = model.modelDescription.outputDescriptionsByName["predictions"]?
                  .multiArrayConstraint,
              output.shape.count == 4,
              output.shape[1].intValue == 5
        else {
            DebugLog.log("OmniParser", "not an OmniParser detector: \(modelURL.lastPathComponent)")
            return nil
        }
        self.model = model
        self.confidenceThreshold = Float(confidenceThreshold)
    }

    func recognizeText(
        in image: CGImage,
        windowSize: CGSize,
        contentBounds: CGRect
    ) throws -> [RawTextElement] {
        let letterbox = Self.letterbox(forWidth: image.width, height: image.height)
        guard let input = Self.makeInputTensor(image: image, letterbox: letterbox) else { return [] }
        let provider = try MLDictionaryFeatureProvider(
            dictionary: ["image": MLFeatureValue(multiArray: input)])

        lock.lock()
        let output: MLFeatureProvider
        do {
            output = try model.prediction(from: provider)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        guard let predictions = output.featureValue(for: "predictions")?.multiArrayValue,
              predictions.dataType == .float16
        else { return [] }

        let detections = Self.decode(
            predictions: predictions,
            letterbox: letterbox,
            confidenceThreshold: confidenceThreshold
        )
        let mapping = WindowPointMapping(
            imageWidth: image.width, imageHeight: image.height,
            windowSize: windowSize, contentBounds: contentBounds)
        return detections.compactMap { detection in
            let bbox = Self.visionBoundingBox(
                for: detection.rect, imageWidth: image.width, imageHeight: image.height)
            let element = mapping.element(
                text: CoreMLElementDetector.iconLabel,
                bbox: bbox,
                confidence: detection.score,
                kind: .elementBox
            )
            return mapping.contains(element) ? element : nil
        }
    }

    // MARK: - Pure geometry and decoding

    /// Letterbox geometry for fitting an image into the detector square.
    static func letterbox(forWidth width: Int, height: Int) -> Letterbox {
        let side = Double(inputSide)
        let scale = min(side / Double(max(width, 1)), side / Double(max(height, 1)))
        let scaledWidth = max(1, Int((Double(width) * scale).rounded()))
        let scaledHeight = max(1, Int((Double(height) * scale).rounded()))
        return Letterbox(
            scale: scale,
            width: scaledWidth,
            height: scaledHeight,
            padX: (inputSide - scaledWidth) / 2,
            padY: (inputSide - scaledHeight) / 2
        )
    }

    /// Convert a detection rectangle in original image pixels to Vision's
    /// normalized bottom-left box for `WindowPointMapping`.
    static func visionBoundingBox(
        for rect: CGRect, imageWidth: Int, imageHeight: Int
    ) -> CGRect {
        let width = CGFloat(max(imageWidth, 1))
        let height = CGFloat(max(imageHeight, 1))
        return CGRect(
            x: rect.minX / width,
            y: 1.0 - rect.maxY / height,
            width: rect.width / width,
            height: rect.height / height
        )
    }

    /// Decode raw `[1, 5, 420, 20]` YOLO output. The array's strides can
    /// include row padding, so every value is addressed through the
    /// `MLMultiArray` stride table rather than a contiguous pointer offset.
    static func decode(
        predictions: MLMultiArray,
        letterbox: Letterbox,
        confidenceThreshold: Float
    ) -> [Detection] {
        guard predictions.shape.count == 4 else { return [] }
        let columns = predictions.shape[3].intValue
        let strides = predictions.strides.map(\.intValue)
        let values = predictions.dataPointer.assumingMemoryBound(to: Float16.self)

        func value(channel: Int, anchor: Int) -> Float {
            let row = anchor / columns
            let column = anchor % columns
            return Float(values[
                channel * strides[1] + row * strides[2] + column * strides[3]
            ])
        }

        var detections: [Detection] = []
        var anchor = 0
        for stride in anchorStrides {
            let grid = inputSide / stride
            let strideValue = Float(stride)
            for gridY in 0..<grid {
                for gridX in 0..<grid {
                    defer { anchor += 1 }
                    let logit = value(channel: 0, anchor: anchor)
                    let score = 1.0 / (1.0 + exp(-logit))
                    guard score >= confidenceThreshold else { continue }

                    let left = value(channel: 1, anchor: anchor) * strideValue
                    let top = value(channel: 2, anchor: anchor) * strideValue
                    let right = value(channel: 3, anchor: anchor) * strideValue
                    let bottom = value(channel: 4, anchor: anchor) * strideValue
                    let centerX = (Float(gridX) + 0.5) * strideValue
                    let centerY = (Float(gridY) + 0.5) * strideValue

                    let detectorRect = CGRect(
                        x: CGFloat(centerX - left),
                        y: CGFloat(centerY - top),
                        width: CGFloat(left + right),
                        height: CGFloat(top + bottom)
                    )
                    let originalRect = CGRect(
                        x: (detectorRect.minX - CGFloat(letterbox.padX)) / CGFloat(letterbox.scale),
                        y: (detectorRect.minY - CGFloat(letterbox.padY)) / CGFloat(letterbox.scale),
                        width: detectorRect.width / CGFloat(letterbox.scale),
                        height: detectorRect.height / CGFloat(letterbox.scale)
                    )
                    guard originalRect.width > 1, originalRect.height > 1 else { continue }
                    detections.append(Detection(rect: originalRect, score: score))
                }
            }
        }
        return nonMaximumSuppression(
            detections, iouThreshold: nmsIoUThreshold, maxCount: maxDetections)
    }

    /// Greedy NMS by descending confidence.
    static func nonMaximumSuppression(
        _ detections: [Detection], iouThreshold: Double, maxCount: Int
    ) -> [Detection] {
        let sorted = detections.sorted { $0.score > $1.score }
        var kept: [Detection] = []
        for detection in sorted {
            if kept.contains(where: { intersectionOverUnion($0.rect, detection.rect) > iouThreshold }) {
                continue
            }
            kept.append(detection)
            if kept.count >= maxCount { break }
        }
        return kept
    }

    /// Intersection over union of two rectangles.
    static func intersectionOverUnion(_ lhs: CGRect, _ rhs: CGRect) -> Double {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        let intersectionArea = Double(intersection.width * intersection.height)
        let unionArea = Double(lhs.width * lhs.height) + Double(rhs.width * rhs.height) - intersectionArea
        guard unionArea > 0 else { return 0 }
        return intersectionArea / unionArea
    }

    // MARK: - Tensor input

    /// Build the `[1, 3, 640, 640]` Float16 NCHW tensor expected by the
    /// detector, with centered gray letterboxing.
    private static func makeInputTensor(
        image: CGImage, letterbox: Letterbox
    ) -> MLMultiArray? {
        let side = inputSide
        var rgba = [UInt8](repeating: letterboxPadding, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &rgba,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(
            image,
            in: CGRect(
                x: letterbox.padX, y: letterbox.padY,
                width: letterbox.width, height: letterbox.height
            )
        )

        guard let input = try? MLMultiArray(
            shape: [1, 3, NSNumber(value: side), NSNumber(value: side)],
            dataType: .float16
        ) else { return nil }
        let strides = input.strides.map(\.intValue)
        let values = input.dataPointer.assumingMemoryBound(to: Float16.self)
        for y in 0..<side {
            for x in 0..<side {
                let index = y * side + x
                let base = y * strides[2] + x * strides[3]
                let offset = index * 4
                values[base] = Float16(Float(rgba[offset]) / 255.0)
                values[strides[1] + base] = Float16(Float(rgba[offset + 1]) / 255.0)
                values[2 * strides[1] + base] = Float16(Float(rgba[offset + 2]) / 255.0)
            }
        }
        return input
    }
}
