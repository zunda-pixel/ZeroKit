#if os(macOS)
import AppKit
import CoreText
import Metal
import XCTest
@testable import ZeroKitCore

@MainActor
final class SubpixelOriginTests: XCTestCase {
    private func atlas() throws -> GlyphAtlas {
        try XCTUnwrap(GlyphAtlas(device: try XCTUnwrap(MTLCreateSystemDefaultDevice())))
    }

    /// CoreGraphics adds the start of the line and the advance of the glyph, then rounds down.
    func testFractionTakesPartInEveryGlyphPosition() throws {
        let atlas = try atlas()
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 15.3, nil)
        let text = "日本語の文字"
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        for fraction in stride(from: Float(0), to: 1, by: 0.125) {
            let shaped = atlas.shapeLine(text: text, descriptor: .resolved(font), sizePt: 15.3, scale: 3, originFractionPx: fraction)
            for (index, glyph) in shaped.glyphs.enumerated() {
                let exact = Float(CTLineGetOffsetForStringIndex(line, index, nil)) * 3 + fraction
                XCTAssertEqual((glyph.xPt * 3).rounded(), floorf(exact + 0.002), "\(fraction) \(index)")
            }
        }
    }

    /// Color glyphs have no subpixel phase. CoreGraphics rounds the left edge of their picture.
    func testColorGlyphRoundsItsLeftEdge() throws {
        let atlas = try atlas()
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 15, nil)
        let starts = [0, 0.125, 0.25, 0.5, 0.875].map { (fraction: Float) in
            (atlas.shapeLine(text: "😲", descriptor: .resolved(font), sizePt: 15, scale: 3, originFractionPx: fraction).glyphs[0].xPt * 3).rounded()
        }
        XCTAssertEqual(starts, [0, 0, 1, 1, 1])
    }

    func testStartsOnWholePixelByDefault() throws {
        let atlas = try atlas()
        let font = FontDescriptor.resolved(CTFontCreateWithName("Menlo-Regular" as CFString, 14, nil))
        let plain = atlas.shapeLine(text: "abc", descriptor: font, sizePt: 14, scale: 2)
        let whole = atlas.shapeLine(text: "abc", descriptor: font, sizePt: 14, scale: 2, originFractionPx: 0)
        XCTAssertEqual(plain.glyphs.map(\.xPt), whole.glyphs.map(\.xPt))
    }
}
#endif
