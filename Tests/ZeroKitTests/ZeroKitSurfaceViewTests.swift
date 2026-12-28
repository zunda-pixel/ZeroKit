#if os(macOS)
import AppKit
import XCTest
import simd
import ZeroKitCore
import ZeroKitMacSurface
import ZeroKitTestKit

@MainActor
final class ZeroKitSurfaceViewTests: XCTestCase {
    private final class Scene: ZeroKitSurfaceDelegate {
        var fill = SIMD4<Float>(1, 0, 0, 1)
        var remainingSteps = 0
        var stepCount = 0
        var buildCount = 0
        var pressedIDs: [String] = []
        var focusedIDs: [String] = []

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
            stepCount += 1
            defer { remainingSteps -= 1 }
            return remainingSteps > 0
        }

        func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool) {
            buildCount += 1
            ctx.skipDefaultBackdrop = true
            ctx.clearColor = SIMD4(0, 0, 1, 1)
            ctx.addRect(CGRect(x: 0, y: 0, width: 100, height: 40), fill: fill)
            ctx.registerHit(HitRegion(id: "row", rectPt: CGRect(x: 0, y: 0, width: 100, height: 40), role: .button, label: "Row", value: "On"))
            ctx.registerHit(HitRegion(
                id: "clipped",
                rectPt: CGRect(x: 0, y: 60, width: 100, height: 80),
                clipRectPt: CGRect(x: 0, y: 0, width: 200, height: 100),
                role: .staticText,
                label: "Clipped",
                isEnabled: false
            ))
        }

        func handleAccessibilityPress(id: String) -> Bool {
            pressedIDs.append(id)
            return true
        }

        func handleAccessibilityFocus(id: String) {
            focusedIDs.append(id)
        }

        func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)] {
            actionID == "row" ? [(name: "Open", handler: { true })] : []
        }
    }

    private func makeSurface(_ scene: Scene) throws -> ZeroKitSurfaceView {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal GPU available") }
        let surface = try ZeroKitSurfaceView()
        surface.delegate = scene
        surface.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        return surface
    }

    private func makeWindow(showing surface: ZeroKitSurfaceView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        return window
    }

    func testDrawsSceneFromTopLeft() throws {
        let scene = Scene()
        let surface = try makeSurface(scene)
        let image = try XCTUnwrap(surface.captureImage(scale: 2))
        XCTAssertEqual(image.width, 400)
        XCTAssertEqual(image.height, 200)
        let inside = try XCTUnwrap(PixelOracle.samplePixel(in: image, x: 100, y: 40))
        XCTAssertGreaterThan(inside.x, 0.9)
        XCTAssertLessThan(inside.z, 0.2)
        let outside = try XCTUnwrap(PixelOracle.samplePixel(in: image, x: 100, y: 120))
        XCTAssertGreaterThan(outside.z, 0.9)
        XCTAssertLessThan(outside.x, 0.2)
    }

    func testNeverTakesMouseEvents() throws {
        let scene = Scene()
        let surface = try makeSurface(scene)
        let container = NSView(frame: surface.frame)
        container.addSubview(surface)
        XCTAssertNil(surface.hitTest(NSPoint(x: 50, y: 20)))
        XCTAssertTrue(container.hitTest(NSPoint(x: 50, y: 20)) === container)
        XCTAssertFalse(surface.acceptsFirstResponder)
    }

    func testResizeRendersBeforeReturning() throws {
        let scene = Scene()
        let surface = try makeSurface(scene)
        let window = makeWindow(showing: surface)
        defer { window.close() }
        window.orderFrontRegardless()
        let count = scene.buildCount
        surface.setFrameSize(NSSize(width: 240, height: 120))
        XCTAssertEqual(scene.buildCount, count + 1)
        XCTAssertEqual(surface.lastScene?.viewportPt, CGSize(width: 240, height: 120))
    }

    func testRendersUntilAnimationEndsAndThenIdles() throws {
        let scene = Scene()
        let surface = try makeSurface(scene)
        let window = makeWindow(showing: surface)
        defer { window.close() }
        window.orderFrontRegardless()
        scene.remainingSteps = 5
        surface.requestRender()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.2))
        guard scene.stepCount > 0 else { throw XCTSkip("The display is asleep, so its display link does not fire") }
        XCTAssertGreaterThanOrEqual(scene.buildCount, 5)
        let idleSteps = scene.stepCount
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertEqual(scene.stepCount, idleSteps)
        surface.requestRender()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertGreaterThan(scene.stepCount, idleSteps)
    }

    func testProjectsHitRegionsToVoiceOver() throws {
        let scene = Scene()
        let surface = try makeSurface(scene)
        let window = makeWindow(showing: surface)
        defer { window.close() }
        window.orderFrontRegardless()
        surface.setFrameSize(NSSize(width: 200, height: 101))
        surface.setFrameSize(NSSize(width: 200, height: 100))
        let children = try XCTUnwrap(surface.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.map { $0.accessibilityIdentifier() }, ["row", "clipped"])

        let row = try XCTUnwrap(children.first)
        XCTAssertEqual(row.accessibilityRole(), .button)
        XCTAssertEqual(row.accessibilityLabel(), "Row")
        XCTAssertEqual(row.accessibilityValue() as? String, "On")
        XCTAssertTrue(row.accessibilityParent() as? NSView === surface)
        XCTAssertEqual(row.accessibilityFrame(), NSRect(x: 100, y: 160, width: 100, height: 40))
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertEqual(scene.pressedIDs, ["row"])
        row.setAccessibilityFocused(true)
        XCTAssertEqual(scene.focusedIDs, ["row"])
        XCTAssertEqual(row.accessibilityCustomActions()?.map(\.name), ["Open"])

        let clipped = try XCTUnwrap(children.last)
        XCTAssertEqual(clipped.accessibilityRole(), .staticText)
        XCTAssertFalse(clipped.isAccessibilityEnabled())
        XCTAssertEqual(clipped.accessibilityFrame(), NSRect(x: 100, y: 100, width: 100, height: 40))
        XCTAssertTrue(surface.accessibilityChildren()?.first as? NSAccessibilityElement === row)
    }
}
#endif
