import AppKit
import CoreGraphics
import TokenUsageCore

@MainActor
enum MenuBarStatusRenderer {
    private static let barHeight: CGFloat = 22
    private static let logoSize: CGFloat = 13
    private static let outerPadding: CGFloat = 2
    private static let logoTextGap: CGFloat = 5
    private static let dividerGap: CGFloat = 6
    private static let dividerWidth: CGFloat = 1
    private static let dividerHeight: CGFloat = 13

    private static let prefixFont = NSFont.monospacedSystemFont(ofSize: 8.5, weight: .medium)
    private static let fiveHourValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
    private static let weeklyValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)

    private struct ColumnSpec {
        let providerID: ProviderID
        let segment: MenuBarDualSegment
        let textWidth: CGFloat
        let lineHeight: CGFloat
    }

    static func renderImage(snapshots: [ProviderID: ProviderSnapshot]) -> NSImage {
        let specs: [ColumnSpec] = ProviderID.allCases.map { providerID in
            let seg = UsageFormatters.menuBarDualSegment(snapshot: snapshots[providerID])
            let topMeasure = measureLine(prefix: "5h ", value: seg.fiveHourText, valueFont: fiveHourValueFont)
            let bottomMeasure = measureLine(prefix: "7d ", value: seg.weeklyText, valueFont: weeklyValueFont)
            return ColumnSpec(
                providerID: providerID,
                segment: seg,
                textWidth: ceil(max(topMeasure.width, bottomMeasure.width)),
                lineHeight: ceil(max(topMeasure.height, bottomMeasure.height))
            )
        }

        let providersWidth = specs.reduce(CGFloat(0)) { partial, spec in
            partial + logoSize + logoTextGap + spec.textWidth
        }
        let separatorsWidth = CGFloat(max(0, specs.count - 1)) * (dividerGap * 2 + dividerWidth)
        let totalWidth = ceil(outerPadding * 2 + providersWidth + separatorsWidth)

        let image = NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Resolve labelColor inside the drawing handler so alpha-derived shades adapt
            // to both light and dark menu bar appearances without turning muddy gray in VibrantDark.
            let resolvedLabel = NSColor.labelColor
            let prefixColor = resolvedLabel.withAlphaComponent(0.74)
            let secondaryValueColor = resolvedLabel.withAlphaComponent(0.86)
            let unavailableColor = resolvedLabel.withAlphaComponent(0.62)
            let dividerColor = resolvedLabel.withAlphaComponent(0.34).cgColor

            var cursorX = outerPadding
            let logoY = (bounds.height - logoSize) / 2.0

            for (idx, spec) in specs.enumerated() {
                if idx > 0 {
                    cursorX += dividerGap
                    let divRect = CGRect(
                        x: cursorX,
                        y: (bounds.height - dividerHeight) / 2.0,
                        width: dividerWidth,
                        height: dividerHeight
                    )
                    ctx.setFillColor(dividerColor)
                    ctx.fill(divRect)
                    cursorX += dividerWidth + dividerGap
                }

                let logoRect = CGRect(x: cursorX, y: logoY, width: logoSize, height: logoSize)
                ProviderLogoRenderer.drawLogo(
                    for: spec.providerID,
                    in: logoRect,
                    context: ctx,
                    openAIColor: resolvedLabel.cgColor
                )
                cursorX += logoSize + logoTextGap

                let topLine = makeLine(
                    prefix: "5h ",
                    value: spec.segment.fiveHourText,
                    health: spec.segment.fiveHourHealth,
                    valueFont: fiveHourValueFont,
                    prefixColor: prefixColor,
                    primaryColor: resolvedLabel,
                    secondaryHealthyColor: secondaryValueColor,
                    unavailableColor: unavailableColor,
                    isSecondaryHealthy: false
                )
                let bottomLine = makeLine(
                    prefix: "7d ",
                    value: spec.segment.weeklyText,
                    health: spec.segment.weeklyHealth,
                    valueFont: weeklyValueFont,
                    prefixColor: prefixColor,
                    primaryColor: resolvedLabel,
                    secondaryHealthyColor: secondaryValueColor,
                    unavailableColor: unavailableColor,
                    isSecondaryHealthy: true
                )

                let lineStep: CGFloat = 9.5
                let blockHeight = lineStep + spec.lineHeight
                let topY = (bounds.height - blockHeight) / 2.0
                let bottomY = topY + lineStep

                topLine.draw(at: NSPoint(x: cursorX, y: topY))
                bottomLine.draw(at: NSPoint(x: cursorX, y: bottomY))

                cursorX += spec.textWidth
            }

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func measureLine(prefix: String, value: String, valueFont: NSFont) -> NSSize {
        let str = NSMutableAttributedString(string: prefix, attributes: [.font: prefixFont])
        str.append(NSAttributedString(string: value, attributes: [.font: valueFont]))
        return str.size()
    }

    private static func makeLine(
        prefix: String,
        value: String,
        health: QuotaHealth,
        valueFont: NSFont,
        prefixColor: NSColor,
        primaryColor: NSColor,
        secondaryHealthyColor: NSColor,
        unavailableColor: NSColor,
        isSecondaryHealthy: Bool
    ) -> NSAttributedString {
        let line = NSMutableAttributedString()
        line.append(NSAttributedString(
            string: prefix,
            attributes: [
                .font: prefixFont,
                .foregroundColor: prefixColor
            ]
        ))

        let valueColor: NSColor
        switch health {
        case .healthy:
            valueColor = isSecondaryHealthy ? secondaryHealthyColor : primaryColor
        case .warning:
            valueColor = .systemOrange
        case .critical:
            valueColor = .systemRed
        case .unavailable:
            valueColor = unavailableColor
        }

        line.append(NSAttributedString(
            string: value,
            attributes: [
                .font: valueFont,
                .foregroundColor: valueColor
            ]
        ))
        return NSAttributedString(attributedString: line)
    }
}
