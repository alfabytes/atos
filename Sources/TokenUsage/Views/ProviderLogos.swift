import AppKit
import CoreGraphics
import SwiftUI
import TokenUsageCore

enum ProviderLogoRenderer {
    static let geminiBaseBlue = (r: 49.0 / 255.0, g: 134.0 / 255.0, b: 255.0 / 255.0)
    static let geminiGlowStops: [(center: CGPoint, rgb: (r: Double, g: Double, b: Double))] = [
        (CGPoint(x: 0.5, y: 0.1), (252.0 / 255.0, 65.0 / 255.0, 61.0 / 255.0)),   // #FC413D top red
        (CGPoint(x: 0.15, y: 0.5), (251.0 / 255.0, 188.0 / 255.0, 4.0 / 255.0)),  // #FBBC04 left yellow
        (CGPoint(x: 0.5, y: 0.9), (0.0 / 255.0, 185.0 / 255.0, 92.0 / 255.0))     // #00B95C bottom green
    ]

    static func geminiPath(in rect: CGRect) -> CGPath {
        SVGPathParser.parse(BrandLogoSVG.geminiPathData, viewBox: BrandLogoSVG.viewBoxSize, into: rect)
    }

    static func openAIPath(in rect: CGRect) -> CGPath {
        SVGPathParser.parse(BrandLogoSVG.openAIPathData, viewBox: BrandLogoSVG.viewBoxSize, into: rect)
    }

    @MainActor
    static func menuBarImage(
        for providerID: ProviderID,
        size: CGFloat = 13
    ) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)

            switch providerID {
            case .gemini:
                ctx.saveGState()
                ctx.addPath(Self.geminiPath(in: bounds))
                ctx.clip()

                let colorSpace = CGColorSpaceCreateDeviceRGB()
                let baseColor = CGColor(
                    colorSpace: colorSpace,
                    components: [geminiBaseBlue.r, geminiBaseBlue.g, geminiBaseBlue.b, 1.0]
                )
                if let baseColor {
                    ctx.setFillColor(baseColor)
                    ctx.fill(bounds)
                }

                let radius = max(bounds.width, bounds.height) * 0.62
                for glow in geminiGlowStops {
                    drawRadialGlow(
                        in: ctx,
                        bounds: bounds,
                        unitCenter: glow.center,
                        rgb: glow.rgb,
                        radius: radius,
                        colorSpace: colorSpace
                    )
                }
                ctx.restoreGState()

            case .codex:
                ctx.addPath(Self.openAIPath(in: bounds))
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillPath()
            }
            return true
        }
        // Gemini stays full 4-color brand mark; OpenAI blossom uses template mode for crisp light/dark adaptation.
        image.isTemplate = (providerID == .codex)
        return image
    }

    private static func drawRadialGlow(
        in ctx: CGContext,
        bounds: CGRect,
        unitCenter: CGPoint,
        rgb: (r: Double, g: Double, b: Double),
        radius: CGFloat,
        colorSpace: CGColorSpace
    ) {
        guard let opaque = CGColor(colorSpace: colorSpace, components: [rgb.r, rgb.g, rgb.b, 1.0]),
              let transparent = CGColor(colorSpace: colorSpace, components: [rgb.r, rgb.g, rgb.b, 0.0]),
              let gradient = CGGradient(
                  colorsSpace: colorSpace,
                  colors: [opaque, transparent] as CFArray,
                  locations: [0.0, 1.0]
              ) else {
            return
        }
        let center = CGPoint(
            x: bounds.minX + bounds.width * unitCenter.x,
            y: bounds.minY + bounds.height * unitCenter.y
        )
        ctx.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsAfterEndLocation]
        )
    }
}

struct GeminiBrandShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ProviderLogoRenderer.geminiPath(in: rect))
    }
}

struct OpenAIBrandShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ProviderLogoRenderer.openAIPath(in: rect))
    }
}

struct ProviderLogoView: View {
    let providerID: ProviderID
    let size: CGFloat

    var body: some View {
        Group {
            switch providerID {
            case .gemini:
                ZStack {
                    Color(
                        red: ProviderLogoRenderer.geminiBaseBlue.r,
                        green: ProviderLogoRenderer.geminiBaseBlue.g,
                        blue: ProviderLogoRenderer.geminiBaseBlue.b
                    )
                    ForEach(Array(ProviderLogoRenderer.geminiGlowStops.enumerated()), id: \.offset) { _, glow in
                        RadialGradient(
                            colors: [
                                Color(red: glow.rgb.r, green: glow.rgb.g, blue: glow.rgb.b),
                                Color(red: glow.rgb.r, green: glow.rgb.g, blue: glow.rgb.b, opacity: 0)
                            ],
                            center: UnitPoint(x: glow.center.x, y: glow.center.y),
                            startRadius: 0,
                            endRadius: size * 0.62
                        )
                    }
                }
                .clipShape(GeminiBrandShape())
            case .codex:
                OpenAIBrandShape()
                    .fill(Color.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
