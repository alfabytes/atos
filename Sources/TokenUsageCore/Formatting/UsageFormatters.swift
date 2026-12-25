import Foundation

public struct MenuBarDualSegment: Sendable, Equatable {
    public let profileLabel: String?
    public let fiveHourText: String
    public let fiveHourHealth: QuotaHealth
    public let weeklyText: String
    public let weeklyHealth: QuotaHealth

    public init(
        profileLabel: String? = nil,
        fiveHourText: String,
        fiveHourHealth: QuotaHealth,
        weeklyText: String,
        weeklyHealth: QuotaHealth
    ) {
        self.profileLabel = profileLabel
        self.fiveHourText = fiveHourText
        self.fiveHourHealth = fiveHourHealth
        self.weeklyText = weeklyText
        self.weeklyHealth = weeklyHealth
    }
}

public struct MenuBarAPISegment: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let shortTag: String
    public let valueText: String
    public let health: QuotaHealth

    public init(id: UUID, shortTag: String, valueText: String, health: QuotaHealth) {
        self.id = id
        self.shortTag = shortTag
        self.valueText = valueText
        self.health = health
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
        menuBarDualSegment(windows: snapshot?.windows ?? [])
    }

    public static func formatProfileLabel(_ rawName: String, maxLength: Int = 10) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxLength > 0 else { return nil }
        if trimmed.count <= maxLength {
            return trimmed
        }
        if maxLength == 1 {
            return String(trimmed.prefix(1))
        }
        return String(trimmed.prefix(maxLength - 1)) + "…"
    }

    public static func menuBarDualSegment(
        windows: [QuotaWindow],
        profileLabel: String? = nil
    ) -> MenuBarDualSegment {
        let fiveHourWindow = windows.first { $0.kind == .fiveHour }
        let weeklyWindow = windows.first { $0.kind == .weekly }

        let fiveHourText = fiveHourWindow.map { "\($0.remainingPercent)%" } ?? "--"
        let fiveHourHealth = fiveHourWindow?.health ?? .unavailable
        let weeklyText = weeklyWindow.map { "\($0.remainingPercent)%" } ?? "--"
        let weeklyHealth = weeklyWindow?.health ?? .unavailable

        return MenuBarDualSegment(
            profileLabel: profileLabel,
            fiveHourText: fiveHourText,
            fiveHourHealth: fiveHourHealth,
            weeklyText: weeklyText,
            weeklyHealth: weeklyHealth
        )
    }

    public static func menuBarColumns(
        snapshots: [ProviderID: ProviderSnapshot],
        selection: MenuBarPinSelection
    ) -> [MenuBarColumn] {
        let effectiveKeys = selection.effectivePinnedKeys(for: snapshots)
        var columns: [MenuBarColumn] = []

        for providerID in ProviderID.allCases {
            let snapshot = snapshots[providerID]
            if MenuBarPinSelection.isUnloadedOrFailedWithoutAccounts(snapshot) {
                let providerKey = MenuBarItemID.provider(providerID).storageKey
                let accountPrefix = "\(providerID.rawValue):"
                if effectiveKeys.contains(providerKey) || effectiveKeys.contains(where: { $0.hasPrefix(accountPrefix) }) {
                    columns.append(
                        MenuBarColumn(
                            providerID: providerID,
                            segments: [menuBarDualSegment(windows: [])]
                        )
                    )
                }
            } else if let snapshot {
                if snapshot.accounts.count > 1 {
                    let resolvedKeys = selection.resolvedAccountKeys(
                        for: providerID,
                        snapshot: snapshot,
                        effectiveKeys: effectiveKeys
                    )
                    let pinnedSegments: [MenuBarDualSegment] = snapshot.accounts.compactMap { account in
                        let key = MenuBarItemID.account(provider: providerID, accountID: account.id).storageKey
                        guard resolvedKeys.contains(key) else { return nil }
                        return menuBarDualSegment(
                            windows: account.windows,
                            profileLabel: formatProfileLabel(account.displayName)
                        )
                    }
                    if !pinnedSegments.isEmpty {
                        columns.append(MenuBarColumn(providerID: providerID, segments: pinnedSegments))
                    }
                } else if snapshot.accounts.count == 1 {
                    let only = snapshot.accounts[0]
                    let providerKey = MenuBarItemID.provider(providerID).storageKey
                    let accountKey = MenuBarItemID.account(provider: providerID, accountID: only.id).storageKey
                    if effectiveKeys.contains(providerKey) || effectiveKeys.contains(accountKey) {
                        let segment = menuBarDualSegment(
                            windows: only.windows.isEmpty ? snapshot.windows : only.windows,
                            profileLabel: formatProfileLabel(only.displayName)
                        )
                        columns.append(MenuBarColumn(providerID: providerID, segments: [segment]))
                    }
                } else {
                    let providerKey = MenuBarItemID.provider(providerID).storageKey
                    if effectiveKeys.contains(providerKey) {
                        columns.append(
                            MenuBarColumn(
                                providerID: providerID,
                                segments: [menuBarDualSegment(windows: snapshot.windows)]
                            )
                        )
                    }
                }
            }
        }

        return columns
    }

    public static func menuBarDualSegments(
        snapshot: ProviderSnapshot?
    ) -> [MenuBarDualSegment] {
        guard let snapshot else {
            return [menuBarDualSegment(windows: [])]
        }
        if snapshot.accounts.count > 1 {
            let working = snapshot.accounts.filter { !$0.windows.isEmpty }
            if !working.isEmpty {
                return working.map { menuBarDualSegment(windows: $0.windows) }
            }
        }
        return [menuBarDualSegment(windows: snapshot.windows)]
    }

    public static func formatCurrency(
        _ amount: Double,
        currency: APICurrency,
        compactForMenuBar: Bool = false
    ) -> String {
        let sign = amount < 0 ? "-" : ""
        let magnitude = abs(amount)

        switch currency {
        case .usd:
            if compactForMenuBar {
                if magnitude >= 1_000 {
                    return "\(sign)$\(formatScaled(magnitude / 1_000, suffix: "k"))"
                }
                return "\(sign)" + String(format: "$%.2f", magnitude)
            }
            if magnitude > 0 && magnitude < 0.01 {
                return "\(sign)" + String(format: "$%.3f", magnitude)
            }
            return "\(sign)" + String(format: "$%.2f", magnitude)

        case .idr:
            if compactForMenuBar {
                if magnitude >= 1_000_000 {
                    return "\(sign)Rp\(formatScaled(magnitude / 1_000_000, suffix: "M"))"
                }
                if magnitude >= 1_000 {
                    return "\(sign)Rp\(formatScaled(magnitude / 1_000, suffix: "k"))"
                }
                return "\(sign)Rp\(Int(magnitude.rounded()))"
            }
            return "\(sign)Rp \(formatDotGroupedInteger(Int64(magnitude.rounded())))"
        }
    }

    private static func formatDotGroupedInteger(_ value: Int64) -> String {
        let digits = String(max(0, value))
        guard digits.count > 3 else { return digits }
        var result = ""
        for (offset, char) in digits.reversed().enumerated() {
            if offset > 0 && offset % 3 == 0 {
                result.append(".")
            }
            result.append(char)
        }
        return String(result.reversed())
    }

    public static func menuBarAPISegment(
        config: APIProviderConfig,
        snapshot: APIUsageSnapshot?
    ) -> MenuBarAPISegment {
        let tag = config.normalizedShortTag
        guard let snapshot else {
            return MenuBarAPISegment(id: config.id, shortTag: tag, valueText: "--", health: .unavailable)
        }
        if let remaining = snapshot.remainingCredits {
            return MenuBarAPISegment(
                id: config.id,
                shortTag: tag,
                valueText: formatCurrency(remaining, currency: snapshot.currency, compactForMenuBar: true),
                health: snapshot.health
            )
        }
        if let todaySpend = snapshot.todaySpend {
            return MenuBarAPISegment(
                id: config.id,
                shortTag: tag,
                valueText: formatCurrency(todaySpend, currency: snapshot.currency, compactForMenuBar: true),
                health: .healthy
            )
        }
        if let totalSpend = snapshot.totalSpend {
            return MenuBarAPISegment(
                id: config.id,
                shortTag: tag,
                valueText: formatCurrency(totalSpend, currency: snapshot.currency, compactForMenuBar: true),
                health: .healthy
            )
        }
        return MenuBarAPISegment(id: config.id, shortTag: tag, valueText: "--", health: .unavailable)
    }

    public static func menuBarAccessibilityLabel(
        snapshots: [ProviderID: ProviderSnapshot]
    ) -> String {
        menuBarAccessibilityLabel(snapshots: snapshots, pinnedAPISegments: [])
    }

    public static func menuBarAccessibilityLabel(
        snapshots: [ProviderID: ProviderSnapshot],
        selection: MenuBarPinSelection,
        pinnedAPISegments: [MenuBarAPISegment] = []
    ) -> String {
        let columns = menuBarColumns(snapshots: snapshots, selection: selection)
        let base: [String] = columns.flatMap { column -> [String] in
            let name = column.providerID.defaultDisplayName
            return column.segments.map { segment in
                let label: String
                if let profileLabel = segment.profileLabel, !profileLabel.isEmpty {
                    label = "\(name) (\(profileLabel))"
                } else {
                    label = name
                }
                return formatAccessibilitySegment(label: label, segment: segment)
            }
        }
        let api = pinnedAPISegments.map { seg in
            seg.health == .unavailable ? "\(seg.shortTag) unavailable" : "\(seg.shortTag) \(seg.valueText)"
        }
        let parts = base + api
        if parts.isEmpty {
            return "ATOS — no providers pinned"
        }
        return parts.joined(separator: "; ")
    }

    public static func menuBarAccessibilityLabel(
        snapshots: [ProviderID: ProviderSnapshot],
        pinnedAPISegments: [MenuBarAPISegment]
    ) -> String {
        let base: [String] = ProviderID.allCases.flatMap { providerID -> [String] in
            let name = providerID.defaultDisplayName
            if let snapshot = snapshots[providerID], snapshot.accounts.count > 1 {
                let working = snapshot.accounts.filter { !$0.windows.isEmpty }
                if !working.isEmpty {
                    return working.map { account in
                        formatAccessibilitySegment(
                            label: "\(name) (\(account.displayName))",
                            segment: menuBarDualSegment(windows: account.windows)
                        )
                    }
                }
            }
            return [
                formatAccessibilitySegment(
                    label: name,
                    segment: menuBarDualSegment(snapshot: snapshots[providerID])
                )
            ]
        }
        let api = pinnedAPISegments.map { seg in
            seg.health == .unavailable ? "\(seg.shortTag) unavailable" : "\(seg.shortTag) \(seg.valueText)"
        }
        return (base + api).joined(separator: "; ")
    }

    private static func formatAccessibilitySegment(
        label: String,
        segment: MenuBarDualSegment
    ) -> String {
        let hasFiveHour = segment.fiveHourHealth != .unavailable
        let hasWeekly = segment.weeklyHealth != .unavailable

        switch (hasFiveHour, hasWeekly) {
        case (true, true):
            return "\(label) 5 hour \(segment.fiveHourText), weekly \(segment.weeklyText)"
        case (true, false):
            return "\(label) 5 hour \(segment.fiveHourText)"
        case (false, true):
            return "\(label) weekly \(segment.weeklyText)"
        case (false, false):
            return "\(label) unavailable"
        }
    }
}
