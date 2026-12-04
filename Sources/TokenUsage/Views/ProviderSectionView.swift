import SwiftUI
import TokenUsageCore

private struct DisclosureHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private final class DisclosureHeightState: ObservableObject {
    @Published var measuredHeight: CGFloat = 0
}

private struct CollapsibleDisclosure<Content: View>: View {
    let isExpanded: Bool
    let topSpacing: CGFloat
    let animation: Animation
    @ViewBuilder let content: () -> Content

    @StateObject private var heightState = DisclosureHeightState()

    var body: some View {
        content()
            .padding(.top, topSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: DisclosureHeightKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(DisclosureHeightKey.self) { newHeight in
                if newHeight > 0 {
                    heightState.measuredHeight = newHeight
                }
            }
            .offset(y: isExpanded ? 0 : -4)
            .frame(
                height: isExpanded ? (heightState.measuredHeight > 0 ? heightState.measuredHeight : nil) : 0,
                alignment: .top
            )
            .opacity(isExpanded ? 1 : 0)
            .clipped()
            .allowsHitTesting(isExpanded)
            .accessibilityHidden(!isExpanded)
            .animation(animation, value: isExpanded)
    }
}

struct ProviderSectionView: View {
    private static let disclosureAnimation = Animation.easeInOut(duration: 0.22)

    let providerID: ProviderID
    let snapshot: ProviderSnapshot?
    @ObservedObject var store: UsageStore

    private var isExpanded: Bool {
        store.expandedProviders.contains(providerID)
    }

    private var titleText: String {
        snapshot?.headerTitle ?? providerID.defaultDisplayName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                Button {
                    withAnimation(Self.disclosureAnimation) {
                        store.toggleExpanded(providerID)
                    }
                } label: {
                    HStack(spacing: 7) {
                        ProviderLogoView(
                            providerID: providerID,
                            size: 15
                        )

                        Text(titleText)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)

                        if let snapshot, snapshot.isStale {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .help(snapshot.errorMessage ?? "Data may be stale")
                        }

                        Spacer()

                        if store.showCharts, let tokens = snapshot?.tokens {
                            Text("Today \(UsageFormatters.formatTokenCount(tokens.todayTokens)) · 7d \(UsageFormatters.formatTokenCount(tokens.sevenDayTokens))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            .animation(Self.disclosureAnimation, value: isExpanded)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let snapshot, snapshot.accounts.count > 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(snapshot.accounts) { account in
                            AccountQuotaCardView(
                                account: account,
                                providerAccent: providerID.accentColor,
                                now: store.countdownNow
                            )
                        }
                    }
                } else if let snapshot, !snapshot.windows.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(snapshot.windows) { window in
                            QuotaRowView(
                                window: window,
                                providerAccent: providerID.accentColor,
                                now: store.countdownNow
                            )
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(snapshot?.errorMessage ?? (store.isRefreshing ? "Loading quota…" : "Quota unavailable"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                    }
                }

                if !store.showCharts, let tokens = snapshot?.tokens {
                    HStack {
                        Text("Daily: \(UsageFormatters.formatTokenCount(tokens.todayTokens)) tok")
                        Spacer()
                        Text("Weekly: \(UsageFormatters.formatTokenCount(tokens.sevenDayTokens)) tok")
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                    )
                }

                if store.showCharts, let series = snapshot?.tokens.dailySeries, !series.isEmpty {
                    TokenSparklineView(points: series, accentColor: providerID.accentColor)
                }
            }

            if let tokens = snapshot?.tokens {
                CollapsibleDisclosure(
                    isExpanded: isExpanded,
                    topSpacing: 9,
                    animation: Self.disclosureAnimation
                ) {
                    ExpandedBreakdownView(tokens: tokens)
                }
            }
        }
    }
}

private struct AccountQuotaCardView: View {
    let account: AccountQuotaSnapshot
    let providerAccent: Color
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(account.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if account.errorMessage != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.orange)
                        .help(account.errorMessage ?? "Quota unavailable")
                }

                Spacer()

                if account.tokens.sevenDayTokens > 0 || account.tokens.todayTokens > 0 {
                    Text("\(UsageFormatters.formatTokenCount(account.tokens.todayTokens)) · 7d \(UsageFormatters.formatTokenCount(account.tokens.sevenDayTokens))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if !account.windows.isEmpty {
                VStack(spacing: 6) {
                    ForEach(account.windows) { window in
                        QuotaRowView(
                            window: window,
                            providerAccent: providerAccent,
                            now: now
                        )
                    }
                }
            } else if let errorMessage = account.errorMessage {
                Text(errorMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}

private struct QuotaRowView: View {
    let window: QuotaWindow
    let providerAccent: Color
    let now: Date

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(window.kind.displayTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Text(UsageFormatters.formatResetCountdown(until: window.resetsAt, now: now))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Text("\(window.remainingPercent)% left")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.primary)
                CircularProgressRingView(
                    remainingPercent: window.remainingPercent,
                    tint: window.health.swiftUIColor(providerDefault: providerAccent)
                )
            }
        }
    }
}

private struct ExpandedBreakdownView: View {
    let tokens: TokenUsageSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if tokens.byModel.isEmpty {
                Text("No token activity in the last 7 days")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Model")
                    Spacer()
                    Text("Today")
                        .frame(width: 54, alignment: .trailing)
                    Text("7d")
                        .frame(width: 54, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)

                ForEach(tokens.byModel) { model in
                    HStack {
                        Text(model.modelName)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(UsageFormatters.formatTokenCount(model.todayTokens))
                            .frame(width: 54, alignment: .trailing)
                        Text(UsageFormatters.formatTokenCount(model.sevenDayTokens))
                            .frame(width: 54, alignment: .trailing)
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
            }

            if tokens.byProfile.count > 1 {
                Divider()
                    .opacity(0.4)
                HStack {
                    Text("Profile")
                    Spacer()
                    Text("Today")
                        .frame(width: 54, alignment: .trailing)
                    Text("7d")
                        .frame(width: 54, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)

                ForEach(tokens.byProfile) { profile in
                    HStack {
                        Text(profile.profileName)
                        Spacer()
                        Text(UsageFormatters.formatTokenCount(profile.todayTokens))
                            .frame(width: 54, alignment: .trailing)
                        Text(UsageFormatters.formatTokenCount(profile.sevenDayTokens))
                            .frame(width: 54, alignment: .trailing)
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }
}
