import SwiftUI
import TokenUsageCore

private final class HeaderHoverState: ObservableObject {
    @Published var isHovered = false
}

private struct HeaderIconChrome<Content: View>: View {
    @StateObject private var hoverState = HeaderHoverState()
    let isDisabled: Bool
    @ViewBuilder let content: () -> Content

    init(isDisabled: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.isDisabled = isDisabled
        self.content = content
    }

    var body: some View {
        content()
            .frame(width: 26, height: 26)
            .foregroundStyle(isDisabled ? .tertiary : (hoverState.isHovered ? .primary : .secondary))
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hoverState.isHovered && !isDisabled ? 0.13 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.primary.opacity(hoverState.isHovered && !isDisabled ? 0.22 : 0.12), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering in
                hoverState.isHovered = hovering
            }
    }
}

private struct PopoverContentHeightKey: PreferenceKey {
    static let defaultValue: Double = 0

    static func reduce(value: inout Double, nextValue: () -> Double) {
        value = max(value, nextValue())
    }
}

private final class PopoverHeightState: ObservableObject {
    @Published var measuredContentHeight: Double = 0
}

struct PopoverRootView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var launchAtLogin: LaunchAtLoginController
    @StateObject private var apiEditor = APIProviderEditorState()
    @StateObject private var heightState = PopoverHeightState()
    let scrollable: Bool
    let onContentSizeChange: ((CGSize, Double) -> Void)?
    let onQuit: () -> Void

    init(
        store: UsageStore,
        launchAtLogin: LaunchAtLoginController,
        scrollable: Bool = true,
        onContentSizeChange: ((CGSize, Double) -> Void)? = nil,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self.launchAtLogin = launchAtLogin
        self.scrollable = scrollable
        self.onContentSizeChange = onContentSizeChange
        self.onQuit = onQuit
    }

    private var popoverWidth: CGFloat {
        store.isAPIProvidersEnabled ? 340 : 332
    }

    private var layoutMetrics: PopoverLayoutMetrics {
        PopoverLayoutMetrics.resolve(measuredHeight: heightState.measuredContentHeight)
    }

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
        let metrics = layoutMetrics
        let content = VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("ATOS")
                        .font(.system(size: 14, weight: .semibold))
                    Text(subtitleText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    if store.isAPIProvidersEnabled {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if apiEditor.isPresented {
                                    apiEditor.isPresented = false
                                } else {
                                    apiEditor.startNew(preset: .openRouter)
                                }
                            }
                        } label: {
                            HeaderIconChrome {
                                Image(systemName: "plus")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("Add API provider")
                    }

                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        HeaderIconChrome(isDisabled: store.isRefreshing) {
                            if store.isRefreshing {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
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

                        if store.isAPIProvidersEnabled {
                            Button("Add API Provider…") {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    apiEditor.startNew(preset: .openRouter)
                                }
                            }
                        }

                        Button("Refresh Now") {
                            Task { await store.refreshAll() }
                        }

                        Button("Quit ATOS") {
                            onQuit()
                        }
                    } label: {
                        HeaderIconChrome {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .focusEffectDisabled()
                    .fixedSize()
                }
            }

            Divider()

            if store.isAPIProvidersEnabled && apiEditor.isPresented {
                APIProviderEditorView(
                    editor: apiEditor,
                    onSave: { config, secretUpdate in
                        withAnimation(.easeInOut(duration: 0.16)) {
                            apiEditor.isPresented = false
                        }
                        Task {
                            await store.upsertAPIProvider(config, secretUpdate: secretUpdate)
                        }
                    },
                    onCancel: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            apiEditor.isPresented = false
                        }
                    }
                )
            }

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

                if store.isAPIProvidersEnabled {
                    APIProvidersSectionView(
                        store: store,
                        onEdit: { config in
                            withAnimation(.easeInOut(duration: 0.16)) {
                                apiEditor.startEditing(
                                    config,
                                    hasStoredKey: store.hasStoredAPIKey(for: config.id)
                                )
                            }
                        }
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
                .focusEffectDisabled()
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(14)
        .frame(width: popoverWidth, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .preference(key: PopoverContentHeightKey.self, value: Double(proxy.size.height))
            }
        )

        if scrollable {
            ScrollView(.vertical, showsIndicators: metrics.needsScroll) {
                content
            }
            .scrollDisabled(!metrics.needsScroll)
            .frame(width: popoverWidth)
            .frame(maxHeight: .infinity, alignment: .top)
            .onPreferenceChange(PopoverContentHeightKey.self) { newHeight in
                guard newHeight > 0 else { return }
                heightState.measuredContentHeight = newHeight
                let resolved = PopoverLayoutMetrics.resolve(measuredHeight: newHeight)
                onContentSizeChange?(
                    CGSize(width: popoverWidth, height: resolved.popoverHeight),
                    resolved.rawClampedHeight
                )
            }
        } else {
            content
        }
    }
}
