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
