import Foundation
import Testing
@testable import TokenUsageCore

@Test func quotaHealthThresholdsMatchSpec() {
    #expect(QuotaHealth.from(remainingPercent: 51) == .healthy)
    #expect(QuotaHealth.from(remainingPercent: 50) == .warning)
    #expect(QuotaHealth.from(remainingPercent: 21) == .warning)
    #expect(QuotaHealth.from(remainingPercent: 20) == .critical)
    #expect(QuotaHealth.from(remainingPercent: 0) == .critical)
    #expect(QuotaHealth.from(remainingPercent: nil) == .unavailable)
}

@Test func snapshotLowestRemainingPercentPicksTightestWindow() {
    let snap = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 83, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 48, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    #expect(snap.lowestRemainingPercent == 48)
    #expect(snap.health == .warning)
    #expect(snap.windows.map(\.kind) == [.fiveHour, .weekly])
}

@Test func accountSnapshotSortsFiveHourAboveWeekly() {
    let account = AccountQuotaSnapshot(
        id: "acc-1",
        displayName: "agy_ayb_pro",
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 16, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 56, resetsAt: nil)
        ],
        tokens: .empty
    )
    #expect(account.windows.map(\.kind) == [.fiveHour, .weekly])
}

@Test func tokenCountFormattingCoversRanges() {
    #expect(UsageFormatters.formatTokenCount(0) == "0")
    #expect(UsageFormatters.formatTokenCount(950) == "950")
    #expect(UsageFormatters.formatTokenCount(1_250) == "1.3K")
    #expect(UsageFormatters.formatTokenCount(640_000) == "640K")
    #expect(UsageFormatters.formatTokenCount(1_840_000) == "1.8M")
    #expect(UsageFormatters.formatTokenCount(1_250_000_000) == "1.3B")
}

@Test func resetCountdownHandlesDaysHoursMinutesAndEpochZero() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    #expect(UsageFormatters.formatResetCountdown(until: nil, now: now) == "Ready")
    #expect(UsageFormatters.formatResetCountdown(until: Date(timeIntervalSince1970: 0), now: now) == "Ready")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(-60), now: now) == "Ready")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(45), now: now) == "Resets in <1m")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(3 * 3600 + 11 * 60), now: now) == "Resets in 3h 11m")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(6 * 86400 + 17 * 3600), now: now) == "Resets in 6d 17h")
}

@Test func menuBarSegmentHandlesAvailableAndUnavailable() {
    let missing = UsageFormatters.menuBarSegment(providerID: .gemini, snapshot: nil)
    #expect(missing.text == "G --")
    #expect(missing.health == .unavailable)

    let available = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: "Plus",
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 90, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let seg = UsageFormatters.menuBarSegment(providerID: .codex, snapshot: available)
    #expect(seg.text == "C 90%")
    #expect(seg.health == .healthy)
}

@Test func menuBarValueSegmentReturnsPercentOrPlaceholderWithoutPrefix() {
    let missing = UsageFormatters.menuBarValueSegment(snapshot: nil)
    #expect(missing.text == "--")
    #expect(missing.health == .unavailable)

    let emptyWindows = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: true,
        errorMessage: "offline"
    )
    let emptySeg = UsageFormatters.menuBarValueSegment(snapshot: emptyWindows)
    #expect(emptySeg.text == "--")
    #expect(emptySeg.health == .unavailable)

    let active = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 32, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let activeSeg = UsageFormatters.menuBarValueSegment(snapshot: active)
    #expect(activeSeg.text == "32%")
    #expect(activeSeg.health == .warning)
}

@Test func menuBarDualSegmentSplitsFiveHourAndWeeklyWithIndependentHealth() {
    let missing = UsageFormatters.menuBarDualSegment(snapshot: nil)
    #expect(missing == MenuBarDualSegment(
        fiveHourText: "--",
        fiveHourHealth: .unavailable,
        weeklyText: "--",
        weeklyHealth: .unavailable
    ))

    let mixed = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 83, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 48, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let mixedSeg = UsageFormatters.menuBarDualSegment(snapshot: mixed)
    #expect(mixedSeg.fiveHourText == "48%")
    #expect(mixedSeg.fiveHourHealth == .warning)
    #expect(mixedSeg.weeklyText == "83%")
    #expect(mixedSeg.weeklyHealth == .healthy)

    let weeklyOnly = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 18, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let weeklyOnlySeg = UsageFormatters.menuBarDualSegment(snapshot: weeklyOnly)
    #expect(weeklyOnlySeg.fiveHourText == "--")
    #expect(weeklyOnlySeg.fiveHourHealth == .unavailable)
    #expect(weeklyOnlySeg.weeklyText == "18%")
    #expect(weeklyOnlySeg.weeklyHealth == .critical)
}

@Test func menuBarAccessibilityLabelDescribesBothWindows() {
    let gemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 69, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 71, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let label = UsageFormatters.menuBarAccessibilityLabel(snapshots: [.gemini: gemini])
    #expect(label == "Gemini Models 5 hour 71%, weekly 69%; Codex unavailable")
}
