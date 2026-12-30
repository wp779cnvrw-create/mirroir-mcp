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
// ABOUTME: Tests the pixel-change fingerprint and its use when OCR labels stay unchanged.
// ABOUTME: Ensures status-bar noise is ignored while display/content changes count.

import CoreGraphics
import Foundation
import HelperLib
import Testing
@testable import mirroir_mcp

@Suite("PixelChangeFingerprint")
struct PixelChangeFingerprintTests {

    private func image(whiteRect: CGRect? = nil) -> CGImage {
        let width = 64
        let height = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let whiteRect {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(whiteRect)
        }
        return context.makeImage()!
    }

    @Test("Status-bar row changes are ignored")
    func statusBarChangeIgnored() throws {
        let baseline = try #require(PixelChangeFingerprint.of(image: image()))
        let topBar = try #require(PixelChangeFingerprint.of(
            image: image(whiteRect: CGRect(x: 0, y: 60, width: 64, height: 4))))

        #expect(!baseline.differs(from: topBar))
    }

    @Test("A content change in the main area is detected")
    func contentChangeDetected() throws {
        let baseline = try #require(PixelChangeFingerprint.of(image: image()))
        let center = try #require(PixelChangeFingerprint.of(
            image: image(whiteRect: CGRect(x: 24, y: 24, width: 16, height: 16))))

        #expect(baseline.differs(from: center))
    }

    @Test("PointTapReport reports a pixel change when OCR labels are identical")
    func pointTapReportSeesPixelChange() {
        let elements = [TapPoint(text: "Calculator", tapX: 200, tapY: 400, confidence: 0.9)]
        let beforeCells = [Double](repeating: 100, count: 32 * 32)
        var afterCells = beforeCells
        afterCells[10 * 32 + 20] = 130
        let before = ScreenDescriber.DescribeResult(
            elements: elements, screenshotBase64: "",
            frameFingerprint: PixelChangeFingerprint(cells: beforeCells))
        let after = ScreenDescriber.DescribeResult(
            elements: elements, screenshotBase64: "",
            frameFingerprint: PixelChangeFingerprint(cells: afterCells))

        let reply = PointTapReport.reply(
            described: "Tapped at (200, 400)", tapped: "the point (200, 400)",
            before: before, after: after)

        #expect(reply.contains("pixel difference"))
        #expect(!reply.contains("read the same"))
    }

    @Test("ScreenChangeWait succeeds on a pixel-only change")
    func screenChangeWaitSeesPixelChange() {
        let elements = [TapPoint(text: "Timers", tapX: 200, tapY: 400, confidence: 0.9)]
        var beforeCells = [Double](repeating: 100, count: 32 * 32)
        var afterCells = beforeCells
        afterCells[12 * 32 + 20] = 140
        let before = ScreenDescriber.DescribeResult(
            elements: elements, screenshotBase64: "",
            frameFingerprint: PixelChangeFingerprint(cells: beforeCells))
        let after = ScreenDescriber.DescribeResult(
            elements: elements, screenshotBase64: "",
            frameFingerprint: PixelChangeFingerprint(cells: afterCells))
        let describer = StubDescriber()
        describer.describeResults = [after]

        let outcome = ScreenChangeWait.run(
            from: elements, timeoutSeconds: 0, describer: describer,
            isCancelled: { false }, baselineFingerprint: before.frameFingerprint)

        #expect(outcome.changed)
    }
}
