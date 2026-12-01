import SwiftUI
import TokenUsageCore

struct PopoverRootView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var launchAtLogin: LaunchAtLoginController
    let onQuit: () -> Void

    private var subtitleText: String {
        if store.isRefreshing {
            return "Refreshing…"
        }
        return UsageFormatters.formatRelativeUpdated(from: store.lastUpdatedAt, now: store.countdownNow)
    }

    private var footerIntervalText: String {
        if store.refreshInterval == .paused {
            return "Auto-refresh · Paused"
        }
        return "Auto-refresh · \(store.refreshInterval.displayLabel)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Token Usage")
                        .font(.system(size: 14, weight: .semibold))
                    Text(subtitleText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Group {
                            if store.isRefreshing {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isRefreshing)
                    .help("Refresh now (⌘R)")
                    .keyboardShortcut("r", modifiers: .command)

                    Menu {
                        Toggle("Show 7-Day Charts", isOn: $store.showCharts)

                        Menu("Refresh Interval") {
                            ForEach(RefreshInterval.allCases, id: \.self) { interval in
                                Button {
                                    store.refreshInterval = interval
                                } label: {
                                    if store.refreshInterval == interval {
                                        Label(interval.menuTitle, systemImage: "checkmark")
                                    } else {
                                        Text(interval.menuTitle)
                                    }
                                }
                            }
                        }

                        if launchAtLogin.isSupported {
                            Toggle("Launch at Login", isOn: Binding(
                                get: { launchAtLogin.isEnabled },
                                set: { launchAtLogin.setEnabled($0) }
                            ))
                        } else {
                            Button("Launch at Login (bundle app first)") {}
                                .disabled(true)
                        }

                        Divider()

                        Button("Refresh Now") {
                            Task { await store.refreshAll() }
                        }

                        Button("Quit Token Usage") {
                            onQuit()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderedButton)
                    .menuIndicator(.hidden)
                    .controlSize(.small)
                    .fixedSize()
                }
            }

            Divider()

            // Provider sections
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(ProviderID.allCases.enumerated()), id: \.element) { index, providerID in
                    if index > 0 {
                        Divider()
                    }
                    ProviderSectionView(
                        providerID: providerID,
                        snapshot: store.snapshots[providerID],
                        store: store
                    )
                }
            }

            Divider()

            // Footer
            HStack {
                Text(footerIntervalText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Quit") {
                    onQuit()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(14)
        .frame(width: 332)
        .fixedSize(horizontal: false, vertical: true)
    }
}
