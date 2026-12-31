#if os(macOS)
import AppKit
import Metal
import XCTest
import ZeroKitCore
import ZeroKitMacSurface
import ZeroKitTestKit

@MainActor
final class BorderWidthTests: XCTestCase {
    private final class Scene: ZeroKitSurfaceDelegate {
        let borderWidth: Float

        init(borderWidth: Float) {
            self.borderWidth = borderWidth
        }

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

        func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool) {
            ctx.skipDefaultBackdrop = true
            ctx.clearColor = SIMD4(0, 0, 0, 1)
            ctx.addRect(
                CGRect(x: 10, y: 10, width: 80, height: 40), radiusPt: 12, fill: .zero,
                border: SIMD4(1, 1, 1, 1), borderWidthPt: borderWidth
            )
        }
    }

    /// The straight part of a border on the pixel grid covers exactly its own pixels, on the inside of the frame.
    func testBorderIsAsWideAsAsked() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal GPU available") }
        for width in [1, 1.5, 2] as [Float] {
            let scene = Scene(borderWidth: width)
            let surface = try ZeroKitSurfaceView()
            surface.delegate = scene
            surface.frame = CGRect(x: 0, y: 0, width: 100, height: 60)
            let image = try XCTUnwrap(surface.captureImage(scale: 2))
            let column = try (15..<30).map { y in try XCTUnwrap(PixelOracle.samplePixel(in: image, x: 100, y: y)).x }
            let covered = column.reduce(0, +)
            XCTAssertEqual(covered, width * 2, accuracy: 0.1, "\(width): \(column)")
        }
    }
}
#endif
