#if os(macOS)
import AppKit
import CoreText
import XCTest
import ZeroKitCore

final class ResolvedFontTests: XCTestCase {
    /// The font CoreText substitutes for `text` when it is drawn with the system font.
    private func substitutedFont(for text: String, sizePt: CGFloat) throws -> CTFont {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: sizePt)]))
        let run = try XCTUnwrap((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        return attributes[kCTFontAttributeName as String] as! CTFont
    }

    /// Characters shared by several scripts keep the font of the paragraph they were laid out in.
    func testKeepsSubstitutedFontForSharedCharacters() throws {
        let korean = try substitutedFont(for: "한국어", sizePt: 17)
        let system = try substitutedFont(for: "日本", sizePt: 17)
        XCTAssertNotEqual(CTFontCopyPostScriptName(korean) as String, CTFontCopyPostScriptName(system) as String)

        let font = FontDescriptor.resolved(korean).makeCTFont(sizePt: 17)
        XCTAssertEqual(CTFontCopyPostScriptName(font) as String, CTFontCopyPostScriptName(korean) as String)
    }

    func testResizesWithoutChangingFace() throws {
        let font = try substitutedFont(for: "한국어", sizePt: 17)
        let resized = FontDescriptor.resolved(font).makeCTFont(sizePt: 34)
        XCTAssertEqual(CTFontGetSize(resized), 34)
        XCTAssertEqual(CTFontCopyPostScriptName(resized) as String, CTFontCopyPostScriptName(font) as String)
    }

    func testEqualFontsShareOneCacheKey() throws {
        let first = FontDescriptor.resolved(CTFontCreateWithName("Menlo-Regular" as CFString, 14, nil))
        let second = FontDescriptor.resolved(CTFontCreateWithName("Menlo-Regular" as CFString, 14, nil))
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        XCTAssertNotEqual(first, .resolved(CTFontCreateWithName("Menlo-Bold" as CFString, 14, nil)))
        XCTAssertNotEqual(first, .system())
    }
}
#endif
