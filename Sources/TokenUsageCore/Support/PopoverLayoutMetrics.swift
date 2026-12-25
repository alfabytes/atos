import Foundation

/// Pure layout metrics and resize-animation gating for ATOS's menu bar popover.
public struct PopoverLayoutMetrics: Sendable, Equatable {
    public static let defaultMinHeight: Double = 120
    public static let defaultMaxHeight: Double = 560
    public static let heightChangeTolerance: Double = 0.5

    public let contentHeight: Double
    public let popoverHeight: Double
    public let rawClampedHeight: Double
    public let needsScroll: Bool

    public init(
        contentHeight: Double,
        popoverHeight: Double,
        rawClampedHeight: Double? = nil,
        needsScroll: Bool
    ) {
        self.contentHeight = contentHeight
        self.popoverHeight = popoverHeight
        self.rawClampedHeight = rawClampedHeight ?? popoverHeight
        self.needsScroll = needsScroll
    }

    public static func resolve(
        measuredHeight: Double,
        minHeight: Double = defaultMinHeight,
        maxHeight: Double = defaultMaxHeight
    ) -> PopoverLayoutMetrics {
        let lowerBound = max(0, minHeight)
        let upperBound = max(lowerBound, maxHeight)

        if measuredHeight == .infinity {
            return PopoverLayoutMetrics(
                contentHeight: upperBound,
                popoverHeight: upperBound,
                rawClampedHeight: upperBound,
                needsScroll: true
            )
        }

        guard measuredHeight.isFinite, measuredHeight > 0 else {
            return PopoverLayoutMetrics(
                contentHeight: lowerBound,
                popoverHeight: lowerBound,
                rawClampedHeight: lowerBound,
                needsScroll: false
            )
        }

        let ceiled = ceil(measuredHeight)
        let contentHeight = max(lowerBound, ceiled)
        let popoverHeight = min(upperBound, contentHeight)
        let rawClampedHeight = min(upperBound, max(lowerBound, measuredHeight))
        return PopoverLayoutMetrics(
            contentHeight: contentHeight,
            popoverHeight: popoverHeight,
            rawClampedHeight: rawClampedHeight,
            needsScroll: contentHeight > upperBound
        )
    }

    public static func shouldApplyResize(currentHeight: Double?, targetHeight: Double) -> Bool {
        guard targetHeight.isFinite else { return false }
        guard let currentHeight else { return true }
        return abs(targetHeight - currentHeight) > heightChangeTolerance
    }

    public static func shouldAnimateResize(
        currentHeight: Double?,
        targetHeight: Double,
        isPopoverShown: Bool
    ) -> Bool {
        guard isPopoverShown, currentHeight != nil else { return false }
        return shouldApplyResize(currentHeight: currentHeight, targetHeight: targetHeight)
    }

    public static func preShowMetrics(
        fittingHeight: Double,
        currentRawHeight: Double?,
        minHeight: Double = defaultMinHeight,
        maxHeight: Double = defaultMaxHeight
    ) -> PopoverLayoutMetrics? {
        let lowerBound = max(0, minHeight)
        guard fittingHeight.isFinite, fittingHeight >= lowerBound else {
            return nil
        }
        let resolved = resolve(
            measuredHeight: fittingHeight,
            minHeight: minHeight,
            maxHeight: maxHeight
        )
        guard shouldApplyResize(
            currentHeight: currentRawHeight,
            targetHeight: resolved.rawClampedHeight
        ) else {
            return nil
        }
        return resolved
    }

    public static func shouldDeferStatusBarUpdate(
        isPopoverShown: Bool,
        currentImageWidth: Double?,
        nextImageWidth: Double
    ) -> Bool {
        guard isPopoverShown,
              let currentImageWidth,
              currentImageWidth.isFinite,
              nextImageWidth.isFinite else {
            return false
        }
        return abs(nextImageWidth - currentImageWidth) > heightChangeTolerance
    }
}
