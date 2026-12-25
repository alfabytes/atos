import Testing
@testable import TokenUsageCore

@Test func popoverLayoutMetricsPassesThroughNormalHeightWithoutScroll() {
    let metrics = PopoverLayoutMetrics.resolve(measuredHeight: 331.4)
    #expect(metrics.contentHeight == 332)
    #expect(metrics.popoverHeight == 332)
    #expect(metrics.needsScroll == false)
}

@Test func popoverLayoutMetricsCapsTallContentAndEnablesScroll() {
    let metrics = PopoverLayoutMetrics.resolve(measuredHeight: 642.2)
    #expect(metrics.contentHeight == 643)
    #expect(metrics.popoverHeight == 560)
    #expect(metrics.needsScroll == true)
}

@Test func popoverLayoutMetricsSanitizesNonFiniteAndTinyHeights() {
    for invalid in [Double.nan, -50, 0, 40] {
        let metrics = PopoverLayoutMetrics.resolve(measuredHeight: invalid)
        #expect(metrics.popoverHeight == PopoverLayoutMetrics.defaultMinHeight)
        #expect(metrics.needsScroll == false)
    }

    let infinite = PopoverLayoutMetrics.resolve(measuredHeight: .infinity)
    #expect(infinite.popoverHeight == PopoverLayoutMetrics.defaultMaxHeight)
    #expect(infinite.needsScroll == true)
}

@Test func popoverLayoutMetricsGatesResizeAndAnimationCleanly() {
    // Initial open or hidden popover: apply without animation
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: nil, targetHeight: 340) == true)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: nil, targetHeight: 340, isPopoverShown: true) == false)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: 340, targetHeight: 460, isPopoverShown: false) == false)

    // Sub-pixel jitter within tolerance: skip apply and animation
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: 340, targetHeight: 340.4) == false)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: 340, targetHeight: 340.4, isPopoverShown: true) == false)

    // Real height change while shown: apply and animate
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: 340, targetHeight: 460) == true)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: 340, targetHeight: 460, isPopoverShown: true) == true)
}

@Test func popoverLayoutMetricsSuppressesSubPixelJitterAcrossIntegerBoundary() {
    let initial = PopoverLayoutMetrics.resolve(measuredHeight: 332.0)
    let tinyJitter = PopoverLayoutMetrics.resolve(measuredHeight: 332.1)
    let downwardJitter = PopoverLayoutMetrics.resolve(measuredHeight: 331.9)

    // 332.0 -> 332.1 (0.1pt) and 332.1 -> 331.9 (0.2pt) cross integer boundaries
    // but stay within heightChangeTolerance (0.5pt) and must NOT trigger a resize.
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: initial.rawClampedHeight, targetHeight: tinyJitter.rawClampedHeight) == false)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: initial.rawClampedHeight, targetHeight: tinyJitter.rawClampedHeight, isPopoverShown: true) == false)
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: tinyJitter.rawClampedHeight, targetHeight: downwardJitter.rawClampedHeight) == false)
}

@Test func popoverLayoutMetricsPreShowMetricsUpdatesAfterClosedRefreshAndSkipsInvalidOrUnchanged() {
    // Unattached view reporting < minHeight should not override initial size
    #expect(PopoverLayoutMetrics.preShowMetrics(fittingHeight: 0, currentRawHeight: nil) == nil)
    #expect(PopoverLayoutMetrics.preShowMetrics(fittingHeight: 48, currentRawHeight: 332) == nil)

    // Closed-state refresh changed height from 332 -> 380: must return updated metrics even when currentRawHeight != nil
    let updated = PopoverLayoutMetrics.preShowMetrics(fittingHeight: 380.2, currentRawHeight: 332.0)
    #expect(updated?.popoverHeight == 381)
    #expect(updated?.rawClampedHeight == 380.2)

    // Reopen with sub-pixel jitter only: skip pre-show resize
    #expect(PopoverLayoutMetrics.preShowMetrics(fittingHeight: 380.4, currentRawHeight: 380.2) == nil)
}

@Test func popoverLayoutMetricsDefersOnlyWidthChangingStatusBarUpdatesWhileShown() {
    // Closed popover never defers
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: false,
            currentImageWidth: 60,
            nextImageWidth: 120
        ) == false
    )

    // Initial nil image width never defers
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: nil,
            nextImageWidth: 120
        ) == false
    )

    // Same-width (or <= 0.5pt) update while shown applies live
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 120,
            nextImageWidth: 120.4
        ) == false
    )

    // Real width change while shown defers until popover closes
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 60,
            nextImageWidth: 120
        ) == true
    )
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 120,
            nextImageWidth: 22
        ) == true
    )

    // Non-finite widths never defer
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: .nan,
            nextImageWidth: 120
        ) == false
    )
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 60,
            nextImageWidth: .infinity
        ) == false
    )
}
