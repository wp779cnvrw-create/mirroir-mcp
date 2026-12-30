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
// ABOUTME: Tests the pixel-evidence probe that prevents keypad labels from receiving Home Screen icon offsets.
// ABOUTME: Uses synthetic Calculator and Home Screen frames with known coordinates.

import CoreGraphics
import HelperLib
import Testing
@testable import mirroir_mcp

@Suite("VisualIconProbe")
struct VisualIconProbeTests {

    private let windowSize = CGSize(width: 362, height: 787)
    private let imageWidth = 434
    private let imageHeight = 944

    private func makeImage(
        fill: CGColor,
        shapes: (CGContext, Double) -> Void = { _, _ in }
    ) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: imageWidth, height: imageHeight,
            bitsPerComponent: 8, bytesPerRow: imageWidth * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let scale = Double(imageWidth) / Double(windowSize.width)
        context.setFillColor(fill)
        context.fill(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        shapes(context, scale)
        return context.makeImage()
    }

    private func fillCircle(
        _ context: CGContext, centerX: Double, centerY: Double,
        radius: Double, scale: Double, color: CGColor
    ) {
        let px = centerX * scale
        let py = centerY * scale
        let pr = radius * scale
        context.setFillColor(color)
        context.fillEllipse(in: CGRect(
            x: px - pr, y: Double(imageHeight) - py - pr,
            width: pr * 2, height: pr * 2
        ))
    }

    private func fillRect(
        _ context: CGContext, centerX: Double, topY: Double,
        width: Double, height: Double, scale: Double, color: CGColor
    ) {
        let px = centerX * scale - width * scale / 2
        let py = topY * scale
        context.setFillColor(color)
        context.fill(CGRect(
            x: px, y: Double(imageHeight) - py - height * scale,
            width: width * scale, height: height * scale
        ))
    }

    private func mapping() -> WindowPointMapping {
        WindowPointMapping(
            imageWidth: imageWidth, imageHeight: imageHeight, windowSize: windowSize,
            contentBounds: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        )
    }

    /// A calculator key: the label is drawn on a bounded circular control, so
    /// the upward icon offset must be suppressed.
    @Test("a keypad key inside a compact control vetoes the icon offset")
    func calculatorKeyIsInsideControl() throws {
        let image = try #require(makeImage(fill: CGColor(red: 0, green: 0, blue: 0, alpha: 1)) { context, scale in
            fillCircle(
                context, centerX: 141, centerY: 529, radius: 32, scale: scale,
                color: CGColor(red: 0.21, green: 0.21, blue: 0.21, alpha: 1)
            )
        })
        let probe = try #require(VisualIconProbe(image: image, mapping: mapping()))
        let key = RawTextElement(
            text: "5", tapX: 141, textTopY: 517, textBottomY: 542,
            bboxWidth: 22, confidence: 1
        )

        #expect(probe.isInsideCompactControl(key))
        #expect(!probe.allowsUpwardIconOffset(for: key))
    }

    /// A Home Screen app label sits directly on the wallpaper; the icon is
    /// above the label, not a compact control around it, so the offset stays.
    @Test("a Home Screen label outside a compact control keeps the icon offset")
    func homeScreenLabelAllowsIconOffset() throws {
        let wallpaper = CGColor(red: 0.12, green: 0.2, blue: 0.3, alpha: 1)
        let image = try #require(makeImage(fill: wallpaper) { context, scale in
            fillRect(
                context, centerX: 141, topY: 350, width: 56, height: 56, scale: scale,
                color: CGColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)
            )
        })
        let probe = try #require(VisualIconProbe(image: image, mapping: mapping()))
        let label = RawTextElement(
            text: "Calendar", tapX: 141, textTopY: 517, textBottomY: 532,
            bboxWidth: 54, confidence: 1
        )

        #expect(!probe.isInsideCompactControl(label))
        #expect(probe.allowsUpwardIconOffset(for: label))
    }
}
