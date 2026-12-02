import AppKit
import Combine
import ServiceManagement
import SwiftUI
import TokenUsageCore

@MainActor
final class LaunchAtLoginController: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    let isSupported: Bool

    init() {
        self.isSupported = Bundle.main.bundleURL.pathExtension == "app"
        refreshStatus()
    }

    func refreshStatus() {
        guard isSupported else {
            isEnabled = false
            return
        }
        isEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setEnabled(_ enabled: Bool) {
        guard isSupported else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Keep UI synchronized with actual OS registration status
        }
        refreshStatus()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var store: UsageStore?
    private var launchAtLogin: LaunchAtLoginController?
    private var cancellables: Set<AnyCancellable> = []
    private var wakeObserver: NSObjectProtocol?
    private var lastPopoverClosedAt: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let defaults = UserDefaults.standard
        let resolver = BinaryResolver.live
        let runner = SubprocessRunner()

        let geminiProvider = GeminiProvider(
            binaryPathProvider: {
                resolver.resolve(
                    binaryName: "agy",
                    overridePath: UserDefaults.standard.string(forKey: BinaryResolver.agyOverrideKey)
                )
            },
            runner: runner,
            sqliteReader: T3SQLiteReader(databasePath: T3SQLiteReader.defaultPath)
        )

        let codexProvider = CodexProvider(
            binaryPathProvider: {
                resolver.resolve(
                    binaryName: "codex",
                    overridePath: UserDefaults.standard.string(forKey: BinaryResolver.codexOverrideKey)
                )
            },
            runner: runner,
            scanner: CodexSessionScanner(sessionsRootPath: CodexSessionScanner.defaultSessionsPath)
        )

        let store = UsageStore(providers: [geminiProvider, codexProvider], userDefaults: defaults)
        let launchAtLogin = LaunchAtLoginController()
        self.store = store
        self.launchAtLogin = launchAtLogin

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            updateStatusBarButton(button, snapshots: store.snapshots)
        }
        self.statusItem = statusItem

        let rootView = PopoverRootView(
            store: store,
            launchAtLogin: launchAtLogin,
            onQuit: { NSApp.terminate(nil) }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = hostingController
        self.popover = popover

        store.$snapshots
            .receive(on: RunLoop.main)
            .sink { [weak self] snapshots in
                self?.updateStatusBarTitle(snapshots: snapshots)
            }
            .store(in: &cancellables)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak store] _ in
            guard let store else { return }
            Task { @MainActor in
                await store.refreshAll()
            }
        }

        store.startTimers()
        Task {
            await store.refreshAll()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.stopTimers()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverClosedAt = Date()
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            if let closedAt = lastPopoverClosedAt, Date().timeIntervalSince(closedAt) < 0.15 {
                return
            }
            launchAtLogin?.refreshStatus()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            if let store {
                Task {
                    await store.refreshIfStale(thresholdSeconds: 30)
                }
            }
        }
    }

    private func updateStatusBarTitle(snapshots: [ProviderID: ProviderSnapshot]) {
        guard let button = statusItem?.button else { return }
        updateStatusBarButton(button, snapshots: snapshots)
    }

    private func updateStatusBarButton(_ button: NSStatusBarButton, snapshots: [ProviderID: ProviderSnapshot]) {
        button.attributedTitle = makeMenuBarTitle(snapshots: snapshots)
        button.setAccessibilityLabel(makeMenuBarAccessibilityLabel(snapshots: snapshots))
    }

    private func makeMenuBarAccessibilityLabel(snapshots: [ProviderID: ProviderSnapshot]) -> String {
        ProviderID.allCases.map { providerID in
            let seg = UsageFormatters.menuBarValueSegment(snapshot: snapshots[providerID])
            let name = providerID == .gemini ? "Gemini" : "Codex"
            let value = seg.health == .unavailable ? "unavailable" : seg.text
            return "\(name) \(value)"
        }
        .joined(separator: ", ")
    }

    private func makeMenuBarTitle(snapshots: [ProviderID: ProviderSnapshot]) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let iconSize: CGFloat = 13
        let iconYOffset = (font.capHeight - iconSize) / 2.0
        let result = NSMutableAttributedString()
        let providers = ProviderID.allCases

        for (idx, providerID) in providers.enumerated() {
            if idx > 0 {
                result.append(NSAttributedString(
                    string: "  ·  ",
                    attributes: [
                        .font: font,
                        .foregroundColor: NSColor.tertiaryLabelColor
                    ]
                ))
            }

            let seg = UsageFormatters.menuBarValueSegment(snapshot: snapshots[providerID])
            let attachment = NSTextAttachment()
            attachment.image = ProviderLogoRenderer.menuBarImage(
                for: providerID,
                size: iconSize
            )
            attachment.bounds = CGRect(x: 0, y: iconYOffset, width: iconSize, height: iconSize)
            let attachmentRun = NSMutableAttributedString(attachment: attachment)
            attachmentRun.addAttribute(
                .foregroundColor,
                value: NSColor.labelColor,
                range: NSRange(location: 0, length: attachmentRun.length)
            )
            result.append(attachmentRun)

            result.append(NSAttributedString(
                string: " \(seg.text)",
                attributes: [
                    .font: font,
                    .foregroundColor: seg.health.statusBarNSColor
                ]
            ))
        }
        return result
    }
}

@main
struct TokenUsageMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
