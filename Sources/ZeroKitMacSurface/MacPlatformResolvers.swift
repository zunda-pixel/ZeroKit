#if os(macOS)
import AppKit
import CoreText
import ZeroKitCore
import simd

/// Installs macOS native `NSFontDescriptor.withDesign` resolution into `ZeroKitFontRegistry`
/// so `ZeroKitFontDescriptor.system(design: .monospaced / .serif / .rounded)` resolves genuine
/// Apple SF Mono, New York, and SF Pro Rounded while keeping `ZeroKitCore` 100% AppKit-free.
public enum MacFontResolver {
    private static func nearestNSFontWeight(_ weight: CGFloat) -> NSFont.Weight {
        let candidates: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        return candidates.min(by: { abs($0.rawValue - weight) < abs($1.rawValue - weight) }) ?? .regular
    }

    public static func installIfNeeded() {
        ZeroKitFontRegistry.installPlatformSystemFontResolver { design, weight, sizePt in
            let nsWeight = nearestNSFontWeight(weight)
            let base = NSFont.systemFont(ofSize: sizePt, weight: nsWeight)
            let nsDesign: NSFontDescriptor.SystemDesign
            switch design {
            case .default: nsDesign = .default
            case .monospaced: nsDesign = .monospaced
            case .serif: nsDesign = .serif
            case .rounded: nsDesign = .rounded
            }
            if nsDesign == .default {
                return base as CTFont
            }
            if let designed = base.fontDescriptor.withDesign(nsDesign),
               let resolved = NSFont(descriptor: designed, size: sizePt) {
                return resolved as CTFont
            }
            return nil
        }
    }
}

/// macOS SF Symbols rasterizer plugged into `ZeroKitCore.GlyphAtlas` without importing AppKit in Core.
public enum MacSymbolRasterizer {
    private static func nsWeight(for role: FontRole) -> NSFont.Weight {
        switch role {
        case .regular, .italic, .mono, .serifRegular: return .regular
        case .medium, .monoMedium, .serifMedium: return .medium
        case .semibold, .serifSemibold: return .semibold
        case .bold, .serifBold: return .bold
        case .heavy: return .heavy
        }
    }

    private static func nsColor(from c: SIMD4<Float>) -> NSColor {
        NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
    }

    public static let rasterizer: SymbolRasterizer = { name, pointSize, role, scale in
        styledRasterizer(name, pointSize, role, scale, .monochrome)
    }

    public static let styledRasterizer: StyledSymbolRasterizer = { name, pointSize, role, scale, mode in
        let baseCfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: nsWeight(for: role))
        let cfg: NSImage.SymbolConfiguration
        switch mode {
        case .monochrome:
            cfg = baseCfg.applying(.preferringMonochrome())
        case .hierarchical(let primary):
            cfg = baseCfg.applying(NSImage.SymbolConfiguration(hierarchicalColor: nsColor(from: primary)))
        case .palette(let colors):
            let nsColors = colors.isEmpty ? [NSColor.labelColor] : colors.map(nsColor(from:))
            cfg = baseCfg.applying(NSImage.SymbolConfiguration(paletteColors: nsColors))
        case .multicolor:
            cfg = baseCfg.applying(.preferringMulticolor())
        }
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
            return nil
        }
        let ptSize = img.size
        guard ptSize.width > 0.5, ptSize.height > 0.5 else { return nil }
        let pixW = max(2, Int(ceil(ptSize.width * scale)))
        let pixH = max(2, Int(ceil(ptSize.height * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixW,
            pixelsHigh: pixH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixW * 4,
            bitsPerPixel: 32
        ) else { return nil }
        rep.size = ptSize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(origin: .zero, size: ptSize), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
#endif
