import AppKit
import CoreGraphics
import TokenUsageCore

@MainActor
enum MenuBarStatusRenderer {
    private static let barHeight: CGFloat = 22
    private static let logoSize: CGFloat = 13
    private static let outerPadding: CGFloat = 2
    private static let logoTextGap: CGFloat = 4
    private static let dividerGap: CGFloat = 6
    private static let dividerWidth: CGFloat = 1
    private static let dividerHeight: CGFloat = 12

    private static let prefixFont = NSFont.monospacedSystemFont(ofSize: 8, weight: .medium)
    private static let fiveHourValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
    private static let weeklyValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)

    private struct ColumnLayout {
        let providerID: ProviderID
        let topLine: NSAttributedString
        let bottomLine: NSAttributedString
        let textWidth: CGFloat
    }

    static func renderImage(snapshots: [ProviderID: ProviderSnapshot]) -> NSImage {
        let columns: [ColumnLayout] = ProviderID.allCases.map { providerID in
            let seg = UsageFormatters.menuBarDualSegment(snapshot: snapshots[providerID])
            let top = makeLine(
                prefix: "5h ",
                value: seg.fiveHourText,
                health: seg.fiveHourHealth,
                valueFont: fiveHourValueFont,
                isSecondaryHealthy: false
            )
            let bottom = makeLine(
                prefix: "7d ",
                value: seg.weeklyText,
                health: seg.weeklyHealth,
                valueFont: weeklyValueFont,
                isSecondaryHealthy: true
            )
            let textWidth = ceil(max(top.size().width, bottom.size().width))
            return ColumnLayout(
                providerID: providerID,
                topLine: top,
                bottomLine: bottom,
                textWidth: textWidth
            )
        }

        let providersWidth = columns.reduce(CGFloat(0)) { partial, col in
            partial + logoSize + logoTextGap + col.textWidth
        }
        let separatorsWidth = CGFloat(max(0, columns.count - 1)) * (dividerGap * 2 + dividerWidth)
        let totalWidth = ceil(outerPadding * 2 + providersWidth + separatorsWidth)

        let image = NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            var cursorX = outerPadding
            let logoY = (bounds.height - logoSize) / 2.0

            for (idx, col) in columns.enumerated() {
                if idx > 0 {
                    cursorX += dividerGap
                    let divRect = CGRect(
                        x: cursorX,
                        y: (bounds.height - dividerHeight) / 2.0,
                        width: dividerWidth,
                        height: dividerHeight
                    )
                    ctx.setFillColor(NSColor.tertiaryLabelColor.cgColor)
                    ctx.fill(divRect)
                    cursorX += dividerWidth + dividerGap
                }

                let logoRect = CGRect(x: cursorX, y: logoY, width: logoSize, height: logoSize)
                ProviderLogoRenderer.drawLogo(
                    for: col.providerID,
                    in: logoRect,
                    context: ctx,
                    openAIColor: NSColor.labelColor.cgColor
                )
                cursorX += logoSize + logoTextGap

                let lineHeight = ceil(max(col.topLine.size().height, col.bottomLine.size().height))
                let lineStep: CGFloat = 9.0
                let blockHeight = lineStep + lineHeight
                let topY = (bounds.height - blockHeight) / 2.0
                let bottomY = topY + lineStep

                col.topLine.draw(at: NSPoint(x: cursorX, y: topY))
                col.bottomLine.draw(at: NSPoint(x: cursorX, y: bottomY))

                cursorX += col.textWidth
            }

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func makeLine(
        prefix: String,
        value: String,
        health: QuotaHealth,
        valueFont: NSFont,
        isSecondaryHealthy: Bool
    ) -> NSAttributedString {
        let line = NSMutableAttributedString()
        line.append(NSAttributedString(
            string: prefix,
            attributes: [
                .font: prefixFont,
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
        ))

        let valueColor: NSColor
        if health == .healthy && isSecondaryHealthy {
            valueColor = NSColor.secondaryLabelColor
        } else {
            valueColor = health.statusBarNSColor
        }

        line.append(NSAttributedString(
            string: value,
            attributes: [
                .font: valueFont,
                .foregroundColor: valueColor
            ]
        ))
        return line
    }
}
