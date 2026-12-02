import Foundation

public struct MenuBarDualSegment: Sendable, Equatable {
    public let fiveHourText: String
    public let fiveHourHealth: QuotaHealth
    public let weeklyText: String
    public let weeklyHealth: QuotaHealth

    public init(
        fiveHourText: String,
        fiveHourHealth: QuotaHealth,
        weeklyText: String,
        weeklyHealth: QuotaHealth
    ) {
        self.fiveHourText = fiveHourText
        self.fiveHourHealth = fiveHourHealth
        self.weeklyText = weeklyText
        self.weeklyHealth = weeklyHealth
    }
}

public enum UsageFormatters {
    public static func formatTokenCount(_ count: Int64) -> String {
        let value = Double(max(0, count))
        if value < 1_000 {
            return "\(max(0, count))"
        } else if value < 1_000_000 {
            return formatScaled(value / 1_000, suffix: "K")
        } else if value < 1_000_000_000 {
            return formatScaled(value / 1_000_000, suffix: "M")
        } else {
            return formatScaled(value / 1_000_000_000, suffix: "B")
        }
    }

    private static func formatScaled(_ scaled: Double, suffix: String) -> String {
        if scaled >= 100 {
            return "\(Int(scaled.rounded()))\(suffix)"
        }
        let rounded = (scaled * 10).rounded() / 10
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(rounded))\(suffix)"
        }
        return String(format: "%.1f%@", rounded, suffix)
    }

    public static func formatResetCountdown(until resetsAt: Date?, now: Date) -> String {
        guard let resetsAt, resetsAt.timeIntervalSince1970 > 1 else {
            return "Ready"
        }
        let remaining = resetsAt.timeIntervalSince(now)
        if remaining <= 0 {
            return "Ready"
        }
        if remaining < 60 {
            return "Resets in <1m"
        }
        let totalMinutes = Int(remaining / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return "Resets in \(days)d \(hours)h"
        }
        if hours > 0 {
            return "Resets in \(hours)h \(minutes)m"
        }
        return "Resets in \(minutes)m"
    }

    public static func formatRelativeUpdated(from fetchedAt: Date?, now: Date) -> String {
        guard let fetchedAt else {
            return "Not updated yet"
        }
        let elapsed = max(0, now.timeIntervalSince(fetchedAt))
        if elapsed < 30 {
            return "Updated just now"
        }
        let minutes = Int(elapsed / 60)
        if minutes < 1 {
            return "Updated <1m ago"
        }
        if minutes < 60 {
            return "Updated \(minutes)m ago"
        }
        let hours = minutes / 60
        return "Updated \(hours)h ago"
    }

    public static func menuBarSegment(
        providerID: ProviderID,
        snapshot: ProviderSnapshot?
    ) -> (text: String, health: QuotaHealth) {
        let value = menuBarValueSegment(snapshot: snapshot)
        return ("\(providerID.shortCode) \(value.text)", value.health)
    }

    public static func menuBarValueSegment(
        snapshot: ProviderSnapshot?
    ) -> (text: String, health: QuotaHealth) {
        guard let snapshot, let lowest = snapshot.lowestRemainingPercent else {
            return ("--", .unavailable)
        }
        return ("\(lowest)%", snapshot.health)
    }

    public static func menuBarDualSegment(
        snapshot: ProviderSnapshot?
    ) -> MenuBarDualSegment {
        let windows = snapshot?.windows ?? []
        let fiveHourWindow = windows.first { $0.kind == .fiveHour }
        let weeklyWindow = windows.first { $0.kind == .weekly }

        let fiveHourText = fiveHourWindow.map { "\($0.remainingPercent)%" } ?? "--"
        let fiveHourHealth = fiveHourWindow?.health ?? .unavailable
        let weeklyText = weeklyWindow.map { "\($0.remainingPercent)%" } ?? "--"
        let weeklyHealth = weeklyWindow?.health ?? .unavailable

        return MenuBarDualSegment(
            fiveHourText: fiveHourText,
            fiveHourHealth: fiveHourHealth,
            weeklyText: weeklyText,
            weeklyHealth: weeklyHealth
        )
    }

    public static func menuBarAccessibilityLabel(
        snapshots: [ProviderID: ProviderSnapshot]
    ) -> String {
        ProviderID.allCases.map { providerID in
            let name = providerID.defaultDisplayName
            let seg = menuBarDualSegment(snapshot: snapshots[providerID])
            let hasFiveHour = seg.fiveHourHealth != .unavailable
            let hasWeekly = seg.weeklyHealth != .unavailable

            switch (hasFiveHour, hasWeekly) {
            case (true, true):
                return "\(name) 5 hour \(seg.fiveHourText), weekly \(seg.weeklyText)"
            case (true, false):
                return "\(name) 5 hour \(seg.fiveHourText)"
            case (false, true):
                return "\(name) weekly \(seg.weeklyText)"
            case (false, false):
                return "\(name) unavailable"
            }
        }.joined(separator: "; ")
    }
}
