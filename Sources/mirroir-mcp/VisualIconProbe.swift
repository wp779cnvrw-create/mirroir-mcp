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
// ABOUTME: Checks captured pixels around an OCR label to distinguish a compact control from a Home Screen icon label.
// ABOUTME: Prevents upward icon offsets from moving keypad and toolbar taps into the row above.

import CoreGraphics
import Foundation
import HelperLib

/// Pixel evidence for the tap-point offset heuristic.
///
/// Vision reports text boxes, not buttons. A row of three short labels can be
/// either Home Screen app labels (which sit below their icons) or a keypad
/// (whose labels sit inside their buttons). This probe measures whether the
/// label is enclosed by a compact control surface, so the upward icon offset
/// is applied only when the label is not already inside the target.
final class VisualIconProbe {
    private struct Raster {
        let pixels: [UInt8]
        let width: Int
        let height: Int
    }

    private let image: CGImage
    private let mapping: WindowPointMapping
    private lazy var raster: Raster? = Self.makeRaster(from: image)

    /// Distance outside the text box where the control surface is sampled.
    static let insetPoints = 4.0
    /// Largest distance from the text edge search scans for a control boundary.
    static let maximumControlMarginPoints = 28.0
    /// RGB distance that separates the control surface from the background beyond it.
    static let transitionThreshold = 28.0
    /// Maximum RGB distance between the left and right control surface samples.
    static let localSurfaceTolerance = 24.0
    /// Maximum difference between the left and right control margins.
    static let maximumMarginSkewPoints = 10.0
    /// Sampling step, in window points, during the boundary scan.
    static let scanStepPoints = 1.0

    private struct RGB {
        let r: Double
        let g: Double
        let b: Double
    }

    init(image: CGImage, mapping: WindowPointMapping) {
        self.image = image
        self.mapping = mapping
    }

    private static func makeRaster(from image: CGImage) -> Raster? {
        let imageWidth = image.width
        let imageHeight = image.height
        guard imageWidth > 0, imageHeight > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: imageWidth * imageHeight * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &buffer,
            width: imageWidth,
            height: imageHeight,
            bitsPerComponent: 8,
            bytesPerRow: imageWidth * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        return Raster(pixels: buffer, width: imageWidth, height: imageHeight)
    }

    /// Whether `element` is drawn inside a compact control, such as a
    /// calculator key, where its text center is already the target.
    func isInsideCompactControl(_ element: RawTextElement) -> Bool {
        guard let raster else { return false }
        let centerY = (element.textTopY + element.textBottomY) / 2.0
        let halfWidth = max(element.bboxWidth / 2.0, 1.0)
        let leftX = element.tapX - halfWidth - Self.insetPoints
        let rightX = element.tapX + halfWidth + Self.insetPoints

        let leftPoint = mapping.pixelPoint(windowX: leftX, windowY: centerY)
        let rightPoint = mapping.pixelPoint(windowX: rightX, windowY: centerY)
        guard let leftSurface = color(at: leftPoint, raster: raster),
              let rightSurface = color(at: rightPoint, raster: raster),
              colorDistance(leftSurface, rightSurface) <= Self.localSurfaceTolerance
        else { return false }

        guard let leftMargin = transitionDistance(
            fromWindowX: leftX, windowY: centerY, surface: leftSurface, direction: -1,
            raster: raster
        ), let rightMargin = transitionDistance(
            fromWindowX: rightX, windowY: centerY, surface: rightSurface, direction: 1,
            raster: raster
        ) else { return false }

        return abs(leftMargin - rightMargin) <= Self.maximumMarginSkewPoints
    }

    /// Whether the geometric upward icon offset should be applied for `element`.
    func allowsUpwardIconOffset(for element: RawTextElement) -> Bool {
        !isInsideCompactControl(element)
    }

    /// Distance in window points from `startX` to the first pixel that leaves
    /// `surface`, or nil when no boundary appears within the scan window.
    private func transitionDistance(
        fromWindowX startX: Double,
        windowY: Double,
        surface: RGB,
        direction: Double,
        raster: Raster
    ) -> Double? {
        var distance = Self.scanStepPoints
        while distance <= Self.maximumControlMarginPoints {
            let point = mapping.pixelPoint(
                windowX: startX + direction * distance, windowY: windowY)
            guard let sample = color(at: point, raster: raster) else { return nil }
            if colorDistance(sample, surface) >= Self.transitionThreshold {
                return distance
            }
            distance += Self.scanStepPoints
        }
        return nil
    }

    private func color(at point: CGPoint, raster: Raster) -> RGB? {
        let x = Int(point.x.rounded())
        let y = Int(point.y.rounded())
        guard x >= 0, x < raster.width, y >= 0, y < raster.height else { return nil }
        let offset = (y * raster.width + x) * 4
        return RGB(
            r: Double(raster.pixels[offset]),
            g: Double(raster.pixels[offset + 1]),
            b: Double(raster.pixels[offset + 2])
        )
    }

    private func colorDistance(_ lhs: RGB, _ rhs: RGB) -> Double {
        let dr = lhs.r - rhs.r
        let dg = lhs.g - rhs.g
        let db = lhs.b - rhs.b
        return sqrt(dr * dr + dg * dg + db * db)
    }
}
