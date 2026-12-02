import SwiftUI
import TokenUsageCore

struct APIProvidersSectionView: View {
    @ObservedObject var store: UsageStore
    let onEdit: (APIProviderConfig) -> Void

    var body: some View {
        if !store.apiConfigs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(store.apiConfigs) { config in
                    Divider()
                    APIProviderCardView(
                        config: config,
                        snapshot: store.apiSnapshots[config.id],
                        isRefreshing: store.isRefreshing,
                        onTogglePin: {
                            store.togglePinAPIProvider(id: config.id)
                        },
                        onEdit: {
                            onEdit(config)
                        },
                        onDelete: {
                            store.removeAPIProvider(id: config.id)
                        }
                    )
                }
            }
        }
    }
}

private struct APIProviderCardView: View {
    let config: APIProviderConfig
    let snapshot: APIUsageSnapshot?
    let isRefreshing: Bool
    let onTogglePin: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var healthColor: Color {
        guard let snapshot else { return .secondary }
        return snapshot.health.swiftUIColor(providerDefault: .green)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: config.kind == .openRouter ? "arrow.triangle.branch" : "server.rack")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(config.kind == .openRouter ? Color.purple : Color.cyan)
                    .frame(width: 15, height: 15)

                Text(config.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let keyLabel = snapshot?.keyLabel, !keyLabel.isEmpty {
                    Text(keyLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let snapshot, snapshot.isStale {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .help(snapshot.errorMessage ?? "Data may be stale")
                }

                Spacer(minLength: 4)

                Button(action: onTogglePin) {
                    HStack(spacing: 3) {
                        Image(systemName: config.pinToMenuBar ? "pin.fill" : "pin")
                            .font(.system(size: 9))
                        Text(config.pinToMenuBar ? "Pinned" : "Pin")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(config.pinToMenuBar ? .green : .secondary)
                    .background(
                        Capsule()
                            .fill(config.pinToMenuBar ? Color.green.opacity(0.14) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        Capsule()
                            .stroke(config.pinToMenuBar ? Color.green.opacity(0.35) : Color.primary.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(config.pinToMenuBar ? "Unpin from menu bar" : "Pin balance to menu bar")

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Edit \(config.name)")

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Remove \(config.name)")
            }

            if let snapshot, (snapshot.remainingCredits != nil || snapshot.hasAnySpendMetrics) {
                if let remaining = snapshot.remainingCredits {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Remaining Credits")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            HStack(spacing: 3) {
                                Text(UsageFormatters.formatCurrency(remaining, currency: snapshot.currency))
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(healthColor)
                                if let limit = snapshot.totalLimit, limit > 0 {
                                    Text("/ \(UsageFormatters.formatCurrency(limit, currency: snapshot.currency))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let pct = snapshot.remainingPercent {
                            CreditProgressBarView(percent: pct, tint: healthColor)
                        }
                    }
                }

                if snapshot.hasAnySpendMetrics {
                    APISpendStripView(snapshot: snapshot)
                }
            } else {
                HStack(spacing: 6) {
                    Text(snapshot?.errorMessage ?? (isRefreshing ? "Loading usage…" : "Configure endpoint or key"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    Button("Edit") {
                        onEdit()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.08))
                )
            }
        }
    }
}

private struct CreditProgressBarView: View {
    let percent: Int
    let tint: Color

    private var ratio: CGFloat {
        CGFloat(max(0, min(100, percent))) / 100.0
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.11))
                Capsule()
                    .fill(tint)
                    .frame(width: max(4, proxy.size.width * ratio))
            }
        }
        .frame(height: 5)
        .accessibilityLabel("\(percent) percent remaining")
    }
}

private struct APISpendStripView: View {
    let snapshot: APIUsageSnapshot

    private var items: [(label: String, amount: Double)] {
        var result: [(String, Double)] = []
        if let today = snapshot.todaySpend { result.append(("Today", today)) }
        if let seven = snapshot.sevenDaySpend { result.append(("7d", seven)) }
        if let thirty = snapshot.thirtyDaySpend { result.append(("30d", thirty)) }
        if result.isEmpty, let total = snapshot.totalSpend {
            result.append(("Total", total))
        }
        return result
    }

    var body: some View {
        HStack {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                if idx > 0 {
                    Spacer(minLength: 6)
                }
                Text("\(item.label): \(UsageFormatters.formatCurrency(item.amount, currency: snapshot.currency))")
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
    }
}
