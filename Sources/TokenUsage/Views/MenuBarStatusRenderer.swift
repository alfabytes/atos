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
    private static let accountGap: CGFloat = 4
    private static let accountDividerWidth: CGFloat = 0.75
    private static let accountDividerHeight: CGFloat = 9
    private static let profileLabelGap: CGFloat = 4

    private static let profileLabelFont = NSFont.systemFont(ofSize: 9.5, weight: .medium)
    private static let prefixFont = NSFont.monospacedSystemFont(ofSize: 8.5, weight: .medium)
    private static let fiveHourValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
    private static let weeklyValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)

    @MainActor
    private struct MeasuredDualSegment {
        let segment: MenuBarDualSegment
        let labelWidth: CGFloat
        let labelHeight: CGFloat
        let valuesWidth: CGFloat
        let lineHeight: CGFloat

        var totalWidth: CGFloat {
            (labelWidth > 0 ? labelWidth + profileLabelGap : 0) + valuesWidth
        }
    }

    @MainActor
    private struct ColumnSpec {
        let providerID: ProviderID
        let segments: [MeasuredDualSegment]

        var totalTextWidth: CGFloat {
            let texts = segments.reduce(CGFloat(0)) { $0 + $1.totalWidth }
            let innerDividers = CGFloat(max(0, segments.count - 1)) * (accountGap * 2 + accountDividerWidth)
            return texts + innerDividers
        }
    }

    private struct APIColumnSpec {
        let segment: MenuBarAPISegment
        let tagWidth: CGFloat
        let tagHeight: CGFloat
        let valueWidth: CGFloat
        let valueHeight: CGFloat

        var textWidth: CGFloat {
            ceil(max(tagWidth, valueWidth))
        }
    }

    static func renderImage(
        snapshots: [ProviderID: ProviderSnapshot],
        selection: MenuBarPinSelection = .defaultSelection,
        apiSegments: [MenuBarAPISegment] = []
    ) -> NSImage {
        let resolvedColumns = UsageFormatters.menuBarColumns(
            snapshots: snapshots,
            selection: selection
        )

        if resolvedColumns.isEmpty && apiSegments.isEmpty {
            return renderEmptyFallbackImage()
        }

        let specs: [ColumnSpec] = resolvedColumns.map { column in
            let segments = column.segments.map { seg in
                let labelSize: NSSize
                if let profileLabel = seg.profileLabel, !profileLabel.isEmpty {
                    labelSize = (profileLabel as NSString).size(withAttributes: [.font: profileLabelFont])
                } else {
                    labelSize = .zero
                }
                let topMeasure = measureLine(prefix: "5h ", value: seg.fiveHourText, valueFont: fiveHourValueFont)
                let bottomMeasure = measureLine(prefix: "7d ", value: seg.weeklyText, valueFont: weeklyValueFont)
                return MeasuredDualSegment(
                    segment: seg,
                    labelWidth: ceil(labelSize.width),
                    labelHeight: ceil(labelSize.height),
                    valuesWidth: ceil(max(topMeasure.width, bottomMeasure.width)),
                    lineHeight: ceil(max(topMeasure.height, bottomMeasure.height))
                )
            }
            return ColumnSpec(providerID: column.providerID, segments: segments)
        }

        let apiSpecs: [APIColumnSpec] = apiSegments.map { seg in
            let tagMeasure = (seg.shortTag as NSString).size(withAttributes: [.font: prefixFont])
            let valueMeasure = (seg.valueText as NSString).size(withAttributes: [.font: fiveHourValueFont])
            return APIColumnSpec(
                segment: seg,
                tagWidth: tagMeasure.width,
                tagHeight: tagMeasure.height,
                valueWidth: valueMeasure.width,
                valueHeight: valueMeasure.height
            )
        }

        let providersWidth = specs.reduce(CGFloat(0)) { partial, spec in
            partial + logoSize + logoTextGap + spec.totalTextWidth
        }
        let apiWidth = apiSpecs.reduce(CGFloat(0)) { partial, spec in
            partial + logoSize + logoTextGap + spec.textWidth
        }
        let totalColumns = specs.count + apiSpecs.count
        let separatorsWidth = CGFloat(max(0, totalColumns - 1)) * (dividerGap * 2 + dividerWidth)
        let totalWidth = ceil(outerPadding * 2 + providersWidth + apiWidth + separatorsWidth)

        let image = NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Resolve labelColor inside the drawing handler so alpha-derived shades adapt
            // to both light and dark menu bar appearances without turning muddy gray in VibrantDark.
            let resolvedLabel = NSColor.labelColor
            let profileLabelColor = resolvedLabel.withAlphaComponent(0.88)
            let prefixColor = resolvedLabel.withAlphaComponent(0.74)
            let unavailableColor = resolvedLabel.withAlphaComponent(0.62)
            let dividerColor = resolvedLabel.withAlphaComponent(0.34).cgColor
            let innerDividerColor = resolvedLabel.withAlphaComponent(0.22).cgColor

            var cursorX = outerPadding
            let logoY = (bounds.height - logoSize) / 2.0

            for (idx, spec) in specs.enumerated() {
                if idx > 0 {
                    drawDivider(cursorX: &cursorX, boundsHeight: bounds.height, context: ctx, color: dividerColor)
                }

                let logoRect = CGRect(x: cursorX, y: logoY, width: logoSize, height: logoSize)
                ProviderLogoRenderer.drawLogo(
                    for: spec.providerID,
                    in: logoRect,
                    context: ctx,
                    openAIColor: resolvedLabel.cgColor
                )
                cursorX += logoSize + logoTextGap

                for (segIndex, measured) in spec.segments.enumerated() {
                    if segIndex > 0 {
                        cursorX += accountGap
                        let innerY = (bounds.height - accountDividerHeight) / 2.0
                        ctx.saveGState()
                        ctx.setFillColor(innerDividerColor)
                        ctx.fill(CGRect(x: cursorX, y: innerY, width: accountDividerWidth, height: accountDividerHeight))
                        ctx.restoreGState()
                        cursorX += accountDividerWidth + accountGap
                    }

                    if let profileLabel = measured.segment.profileLabel, measured.labelWidth > 0 {
                        let labelAttr = NSAttributedString(
                            string: profileLabel,
                            attributes: [
                                .font: profileLabelFont,
                                .foregroundColor: profileLabelColor
                            ]
                        )
                        let labelY = (bounds.height - measured.labelHeight) / 2.0
                        labelAttr.draw(at: NSPoint(x: cursorX, y: labelY))
                        cursorX += measured.labelWidth + profileLabelGap
                    }

                    let topLine = makeLine(
                        prefix: "5h ",
                        value: measured.segment.fiveHourText,
                        health: measured.segment.fiveHourHealth,
                        valueFont: fiveHourValueFont,
                        prefixColor: prefixColor,
                        unavailableColor: unavailableColor
                    )
                    let bottomLine = makeLine(
                        prefix: "7d ",
                        value: measured.segment.weeklyText,
                        health: measured.segment.weeklyHealth,
                        valueFont: weeklyValueFont,
                        prefixColor: prefixColor,
                        unavailableColor: unavailableColor
                    )

                    let lineStep: CGFloat = 9.5
                    let blockHeight = lineStep + measured.lineHeight
                    let topY = (bounds.height - blockHeight) / 2.0
                    let bottomY = topY + lineStep

                    topLine.draw(at: NSPoint(x: cursorX, y: topY))
                    bottomLine.draw(at: NSPoint(x: cursorX, y: bottomY))

                    cursorX += measured.valuesWidth
                }
            }

            for (apiIdx, apiSpec) in apiSpecs.enumerated() {
                if !specs.isEmpty || apiIdx > 0 {
                    drawDivider(cursorX: &cursorX, boundsHeight: bounds.height, context: ctx, color: dividerColor)
                }

                let logoRect = CGRect(x: cursorX, y: logoY, width: logoSize, height: logoSize)
                drawRouterGlyph(in: logoRect, context: ctx, strokeColor: resolvedLabel.cgColor)
                cursorX += logoSize + logoTextGap

                let tagAttr = NSAttributedString(
                    string: apiSpec.segment.shortTag,
                    attributes: [
                        .font: prefixFont,
                        .foregroundColor: prefixColor
                    ]
                )
                let valAttr = NSAttributedString(
                    string: apiSpec.segment.valueText,
                    attributes: [
                        .font: fiveHourValueFont,
                        .foregroundColor: valueColor(for: apiSpec.segment.health, unavailableColor: unavailableColor)
                    ]
                )

                let lineStep: CGFloat = 9.5
                let blockHeight = lineStep + apiSpec.valueHeight
                let topY = (bounds.height - blockHeight) / 2.0
                let bottomY = topY + lineStep

                tagAttr.draw(at: NSPoint(x: cursorX, y: topY))
                valAttr.draw(at: NSPoint(x: cursorX, y: bottomY))

                cursorX += apiSpec.textWidth
            }

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func renderEmptyFallbackImage() -> NSImage {
        let size = NSSize(width: barHeight, height: barHeight)
        let image = NSImage(size: size, flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let color = NSColor.labelColor.cgColor

            ctx.saveGState()
            ctx.setShouldAntialias(true)
            ctx.setStrokeColor(color)
            ctx.setFillColor(color)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)

            let center = CGPoint(x: bounds.midX, y: bounds.midY + 0.5)
            let radius: CGFloat = 6.25
            // Open gauge arc spanning 225° across the top (in flipped coordinates, top is -π/2)
            ctx.addArc(
                center: center,
                radius: radius,
                startAngle: .pi * 0.78,
                endAngle: .pi * 2.22,
                clockwise: false
            )
            ctx.strokePath()

            // Gauge needle pointing up-right
            ctx.move(to: center)
            ctx.addLine(to: CGPoint(x: center.x + 3.4, y: center.y - 3.1))
            ctx.strokePath()

            // Center pivot dot
            let dotR: CGFloat = 1.25
            ctx.fillEllipse(in: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2))

            ctx.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawDivider(
        cursorX: inout CGFloat,
        boundsHeight: CGFloat,
        context ctx: CGContext,
        color: CGColor
    ) {
        cursorX += dividerGap
        let divRect = CGRect(
            x: cursorX,
            y: (boundsHeight - dividerHeight) / 2.0,
            width: dividerWidth,
            height: dividerHeight
        )
        ctx.setFillColor(color)
        ctx.fill(divRect)
        cursorX += dividerWidth + dividerGap
    }

    private static func drawRouterGlyph(in rect: CGRect, context ctx: CGContext, strokeColor: CGColor) {
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setStrokeColor(strokeColor)
        ctx.setLineWidth(1.35)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Two clean branching router paths inside rect
        let leftX = rect.minX + rect.width * 0.14
        let midX = rect.minX + rect.width * 0.50
        let rightX = rect.maxX - rect.width * 0.14
        let topY = rect.minY + rect.height * 0.25
        let midY = rect.midY
        let botY = rect.maxY - rect.height * 0.25

        ctx.move(to: CGPoint(x: leftX, y: botY))
        ctx.addLine(to: CGPoint(x: midX, y: topY))
        ctx.addLine(to: CGPoint(x: rightX, y: topY))
        ctx.strokePath()

        ctx.move(to: CGPoint(x: leftX, y: topY))
        ctx.addLine(to: CGPoint(x: midX, y: botY))
        ctx.addLine(to: CGPoint(x: rightX, y: botY))
        ctx.strokePath()

        // Arrow tips on right
        let arrowSize = rect.width * 0.16
        ctx.move(to: CGPoint(x: rightX - arrowSize, y: topY - arrowSize * 0.75))
        ctx.addLine(to: CGPoint(x: rightX, y: topY))
        ctx.addLine(to: CGPoint(x: rightX - arrowSize, y: topY + arrowSize * 0.75))
        ctx.strokePath()

        ctx.move(to: CGPoint(x: rightX - arrowSize, y: botY - arrowSize * 0.75))
        ctx.addLine(to: CGPoint(x: rightX, y: botY))
        ctx.addLine(to: CGPoint(x: rightX - arrowSize, y: botY + arrowSize * 0.75))
        ctx.strokePath()

        // Subtle center dot/hub
        let dotR: CGFloat = 0.8
        ctx.setFillColor(strokeColor)
        ctx.fillEllipse(in: CGRect(x: midX - dotR, y: midY - dotR, width: dotR * 2, height: dotR * 2))

        ctx.restoreGState()
    }

    private static func valueColor(for health: QuotaHealth, unavailableColor: NSColor) -> NSColor {
        switch health {
        case .healthy:
            return .systemGreen
        case .warning:
            return .systemOrange
        case .critical:
            return .systemRed
        case .unavailable:
            return unavailableColor
        }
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
        unavailableColor: NSColor
    ) -> NSAttributedString {
        let line = NSMutableAttributedString()
        line.append(NSAttributedString(
            string: prefix,
            attributes: [
                .font: prefixFont,
                .foregroundColor: prefixColor
            ]
        ))

        let valueColor = valueColor(for: health, unavailableColor: unavailableColor)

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
