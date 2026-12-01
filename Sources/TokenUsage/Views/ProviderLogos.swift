import AppKit
import CoreGraphics
import SwiftUI
import TokenUsageCore

enum ProviderLogoRenderer {
    static func geminiPath(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let scale = min(rect.width, rect.height) / 24.0
        let ox = rect.midX - 12.0 * scale
        let oy = rect.midY - 12.0 * scale

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * scale, y: oy + y * scale)
        }

        let top = pt(12, 1.5)
        let right = pt(22.5, 12)
        let bottom = pt(12, 22.5)
        let left = pt(1.5, 12)
        let center = pt(12, 12)

        path.move(to: top)
        path.addQuadCurve(to: right, control: center)
        path.addQuadCurve(to: bottom, control: center)
        path.addQuadCurve(to: left, control: center)
        path.addQuadCurve(to: top, control: center)
        path.closeSubpath()
        return path
    }

    static func codexPath(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let scale = min(rect.width, rect.height) / 24.0
        let cx = rect.midX
        let cy = rect.midY

        let h: CGFloat = 2.2
        let startX: CGFloat = -h / sqrt(3.0)
        let tangentX: CGFloat = 1.6
        let radius: CGFloat = 3.5
        let lobeCenter = CGPoint(x: tangentX, y: h + radius)
        let startAngle = -CGFloat.pi / 2.0
        let endAngle = 162.0 * CGFloat.pi / 180.0

        for k in 0..<6 {
            let angle = CGFloat(k) * (CGFloat.pi / 3.0)
            var transform = CGAffineTransform.identity
            transform = transform.translatedBy(x: cx, y: cy)
            transform = transform.rotated(by: angle)
            transform = transform.scaledBy(x: scale, y: scale)

            let petal = CGMutablePath()
            petal.move(to: CGPoint(x: startX, y: h))
            petal.addLine(to: CGPoint(x: tangentX, y: h))
            petal.addArc(
                center: lobeCenter,
                radius: radius,
                startAngle: startAngle,
                endAngle: endAngle,
                clockwise: false
            )
            path.addPath(petal, transform: transform)
        }
        return path
    }

    @MainActor
    static func menuBarImage(
        for providerID: ProviderID,
        health: QuotaHealth,
        size: CGFloat = 12
    ) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)

            let drawColor: NSColor = (health == .healthy) ? .black : health.statusBarNSColor
            let cgColor = drawColor.cgColor

            switch providerID {
            case .gemini:
                ctx.addPath(Self.geminiPath(in: bounds))
                ctx.setFillColor(cgColor)
                ctx.fillPath()
            case .codex:
                ctx.addPath(Self.codexPath(in: bounds))
                ctx.setStrokeColor(cgColor)
                ctx.setLineWidth(max(1.2, size * 0.115))
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.strokePath()
            }
            return true
        }
        // Template mode lets macOS adapt healthy glyphs to light/dark menu bar automatically;
        // colored states (amber/red/muted) keep explicit tinting.
        image.isTemplate = (health == .healthy)
        return image
    }
}

struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ProviderLogoRenderer.geminiPath(in: rect))
    }
}

struct CodexKnotShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ProviderLogoRenderer.codexPath(in: rect))
    }
}

struct ProviderLogoView: View {
    let providerID: ProviderID
    let size: CGFloat
    let color: Color

    var body: some View {
        Group {
            switch providerID {
            case .gemini:
                GeminiSparkleShape()
                    .fill(color)
            case .codex:
                CodexKnotShape()
                    .stroke(
                        color,
                        style: StrokeStyle(
                            lineWidth: max(1.25, size * 0.11),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
