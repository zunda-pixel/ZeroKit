#if os(macOS)
import AppKit
import Metal
import QuartzCore
import ZeroKitCore

@MainActor
public protocol ZeroKitSurfaceDelegate: AnyObject {
    /// Advances animations. Returns `true` while another frame is needed.
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool
    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool)
    func handleAccessibilityPress(id: String) -> Bool
    func handleAccessibilityFocus(id: String)
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)]
}

public extension ZeroKitSurfaceDelegate {
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
    func handleAccessibilityPress(id: String) -> Bool { false }
    func handleAccessibilityFocus(id: String) {}
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)] { [] }
}

/// Output-only Metal surface for apps that keep AppKit scrolling, menus and text input:
/// draws a scene and projects its hit regions to VoiceOver, but never takes mouse or keyboard events.
/// Uses public API only, unlike `ZeroKitCanvasView`, whose behind-window glass needs private QuartzCore classes.
@MainActor
public final class ZeroKitSurfaceView: NSView {
    public let compositor: Compositor
    public let renderContext: RenderContext
    public weak var delegate: ZeroKitSurfaceDelegate? {
        didSet { requestRender() }
    }
    public private(set) var lastScene: RenderScene?
    public var sharedTexturePool: TexturePool { compositor.resources.sharedTexturePool() }

    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var isDirty = true
    private var lastStepTime: CFTimeInterval = 0
    private var lastActivityTime: CFTimeInterval = 0
    private let startTime = CACurrentMediaTime()
    private var idleReclaim: DispatchWorkItem?
    private var elements: [String: SurfaceAccessibilityElement] = [:]

    public init(sharedPool: ZeroKitSharedPool? = nil) throws {
        if let sharedPool {
            compositor = Compositor(resources: sharedPool, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        } else {
            guard let device = MTLCreateSystemDefaultDevice() else { throw CompositorError.failedToCreateCommandQueue }
            compositor = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        }
        MacFontResolver.installIfNeeded()
        compositor.atlas.installStyledSymbolRasterizerIfAbsent(MacSymbolRasterizer.styledRasterizer)
        renderContext = RenderContext(atlas: compositor.atlas)
        super.init(frame: .zero)
        metalLayer.device = compositor.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.contentsGravity = .topLeft
        metalLayer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        layer = metalLayer
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
            compositor.enterIdleMemoryReclaim()
        } else {
            requestRender()
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard window != nil else { return }
        isDirty = !render(synchronized: true)
        if isDirty { requestRender() }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        requestRender()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        requestRender()
    }

    public func requestRender() {
        isDirty = true
        lastActivityTime = CACurrentMediaTime()
        idleReclaim?.cancel()
        idleReclaim = nil
        guard window != nil else { return }
        if link == nil {
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        if link?.isPaused == true {
            lastStepTime = 0
            link?.isPaused = false
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = Float(lastStepTime > 0 ? min(1.0 / 20.0, max(1.0 / 240.0, now - lastStepTime)) : 1.0 / 120.0)
        lastStepTime = now
        let isAnimating = (delegate?.step(dt: dt, viewportPt: bounds.size, now: now) ?? false) || (lastScene?.isAnimating ?? false)
        if isDirty || isAnimating {
            isDirty = !render(synchronized: false)
            lastActivityTime = now
        } else if now - lastActivityTime > 0.45 {
            link.isPaused = true
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.link?.isPaused == true else { return }
                    self.compositor.enterIdleMemoryReclaim()
                }
            }
            idleReclaim = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
    }

    private func render(synchronized: Bool) -> Bool {
        guard let window, bounds.width > 1, bounds.height > 1, let delegate else { return false }
        let scale = window.backingScaleFactor
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metalLayer.presentsWithTransaction = synchronized
        metalLayer.maximumDrawableCount = synchronized ? 3 : 2
        var scene = makeScene(for: delegate, scale: Float(scale))
        defer { scene.releaseGeometryStorage() }
        guard let drawable = metalLayer.nextDrawable() else { return false }
        let metrics = compositor.encode(scene: scene, drawable: drawable, presentsWithTransaction: synchronized)
        guard metrics.wasSubmitted else { return false }
        lastScene = scene
        return true
    }

    private func makeScene(for delegate: ZeroKitSurfaceDelegate, scale: Float) -> RenderScene {
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame()
        let isLight = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
        let workspace = NSWorkspace.shared
        renderContext.beginFrame(
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLight,
            time: Float(CACurrentMediaTime() - startTime),
            isRTL: userInterfaceLayoutDirection == .rightToLeft,
            isWindowKey: window?.isKeyWindow ?? true,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
        delegate.buildScene(ctx: renderContext, viewportPt: bounds.size, scale: scale, isLightMode: isLight)
        return renderContext.finishScene()
    }

    /// Renders the current scene offscreen, for snapshots and drag or menu previews. Works without a window.
    public func captureImage(scale: CGFloat? = nil) throws -> CGImage? {
        guard let delegate, bounds.width > 1, bounds.height > 1 else { return nil }
        var scene = makeScene(for: delegate, scale: Float(scale ?? window?.backingScaleFactor ?? 2))
        defer { scene.releaseGeometryStorage() }
        return try compositor.encodeOffscreen(scene: scene).image
    }

    // MARK: - VoiceOver

    public override func isAccessibilityElement() -> Bool { false }

    public override func accessibilityChildren() -> [Any]? {
        guard let scene = lastScene else { return [] }
        var next: [String: SurfaceAccessibilityElement] = [:]
        var children: [SurfaceAccessibilityElement] = []
        for region in scene.hitRegions where next[region.id] == nil {
            let element = elements[region.id] ?? SurfaceAccessibilityElement(host: self)
            element.apply(region)
            next[region.id] = element
            children.append(element)
        }
        elements = next
        return children
    }

    fileprivate func screenFrame(of rect: CGRect) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(rect, to: nil))
    }
}

@MainActor
private final class SurfaceAccessibilityElement: NSAccessibilityElement {
    private weak var host: ZeroKitSurfaceView?
    private var actionID = ""
    private var rect = CGRect.zero

    init(host: ZeroKitSurfaceView) {
        self.host = host
        super.init()
        setAccessibilityParent(host)
    }

    func apply(_ region: HitRegion) {
        actionID = region.actionID
        rect = region.clipRectPt.map { region.rectPt.intersection($0) } ?? region.rectPt
        setAccessibilityIdentifier(region.id)
        setAccessibilityLabel(region.label)
        super.setAccessibilityValue(region.value)
        setAccessibilityHelp(region.help)
        setAccessibilityEnabled(region.isEnabled)
        setAccessibilitySelected(region.isSelected)
        setAccessibilityRole(Self.role(of: region.role))
        let actionID = region.actionID
        setAccessibilityCustomActions(host?.delegate?.accessibilityCustomActions(for: actionID).map { action in
            NSAccessibilityCustomAction(name: action.name, handler: action.handler)
        })
    }

    override func accessibilityFrame() -> NSRect {
        host?.screenFrame(of: rect) ?? .zero
    }

    override func accessibilityPerformPress() -> Bool {
        host?.delegate?.handleAccessibilityPress(id: actionID) ?? false
    }

    override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        super.setAccessibilityFocused(accessibilityFocused)
        if accessibilityFocused { host?.delegate?.handleAccessibilityFocus(id: actionID) }
    }

    private static func role(of role: AXRole) -> NSAccessibility.Role {
        switch role {
        case .button, .menuItem, .pageDot: .button
        case .popUpButton: .popUpButton
        case .toggle, .toggleChip: .checkBox
        case .radioButton, .tab: .radioButton
        case .link: .link
        case .image: .image
        case .staticText, .heading: .staticText
        case .slider, .carousel: .slider
        case .progressIndicator: .progressIndicator
        case .disclosure: .disclosureTriangle
        default: .group
        }
    }
}
#endif
