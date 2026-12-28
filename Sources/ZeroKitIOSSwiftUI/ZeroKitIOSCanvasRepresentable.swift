#if os(iOS)
import SwiftUI
import UIKit
import ZeroKitIOS

/// Drop-in SwiftUI bridge for embedding a `ZeroKitIOSCanvasView` selectively inside an existing iOS app.
public struct ZeroKitIOSCanvasRepresentable: UIViewRepresentable {
    public let controller: ZeroKitIOSPageController
    public var isLightMode: Bool?

    public init(controller: ZeroKitIOSPageController, isLightMode: Bool? = nil) {
        self.controller = controller
        self.isLightMode = isLightMode
    }

    public func makeUIView(context: Context) -> UIView {
        do {
            let view = try ZeroKitIOSCanvasView(frame: .zero)
            view.controller = controller
            if let light = isLightMode {
                view.followSystemAppearance = false
                view.isLightMode = light
            }
            return view
        } catch {
            let label = UILabel()
            label.text = "Metal GPU unavailable: \(error.localizedDescription)"
            label.textAlignment = .center
            label.numberOfLines = 0
            label.textColor = .secondaryLabel
            return label
        }
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        guard let canvas = uiView as? ZeroKitIOSCanvasView else { return }
        canvas.controller = controller
        if let light = isLightMode {
            canvas.followSystemAppearance = false
            canvas.isLightMode = light
        }
        canvas.requestRender()
    }
}
#endif
