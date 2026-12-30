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
// ABOUTME: Captures a small luminance grid of a frame for pixel-change verification.
// ABOUTME: Detects display changes OCR misses while ignoring the status-bar clock.

import CoreGraphics
import Foundation

/// A coarse luminance grid used alongside OCR to tell whether a frame changed.
///
/// OCR misses some single-glyph controls and display values (for example a
/// Calculator display changing from `0` to `8`). A changed grid cell outside
/// the status bar is evidence that the screen changed even when every OCR
/// label stayed the same.
struct PixelChangeFingerprint: Equatable, Sendable {
    /// Grid side in cells.
    static let gridSide = 32
    /// Top rows ignored as status-bar clock/status noise.
    static let ignoredTopRows = 4
    /// Per-cell luminance difference that counts as a pixel change (0–255).
    static let changeThreshold = 8.0

    /// Cell mean luminance in row-major order.
    let cells: [Double]

    /// Build a fingerprint from `image`; nil when the image cannot be drawn.
    static func of(image: CGImage) -> PixelChangeFingerprint? {
        let side = gridSide
        var data = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &data,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        var cells = [Double]()
        cells.reserveCapacity(side * side)
        for cell in 0..<(side * side) {
            let offset = cell * 4
            let r = Double(data[offset])
            let g = Double(data[offset + 1])
            let b = Double(data[offset + 2])
            cells.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
        }
        return PixelChangeFingerprint(cells: cells)
    }

    /// True when a grid cell outside the status bar differs by at least
    /// `changeThreshold` from the same cell in `other`.
    func differs(from other: PixelChangeFingerprint) -> Bool {
        guard cells.count == other.cells.count, cells.count == Self.gridSide * Self.gridSide else {
            return true
        }
        for row in Self.ignoredTopRows..<Self.gridSide {
            let start = row * Self.gridSide
            for column in 0..<Self.gridSide {
                if abs(cells[start + column] - other.cells[start + column]) >= Self.changeThreshold {
                    return true
                }
            }
        }
        return false
    }
}
