import AppKit
import Combine
import QuartzCore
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
    private var currentRawPopoverHeight: Double?
    private var hasPendingStatusBarUpdate = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()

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
            sqliteReader: T3SQLiteReader(databasePath: T3SQLiteReader.defaultPath),
            accountsProvider: {
                T3AccountDiscovery.live.discoverAntigravityAccounts()
            }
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

        let store = UsageStore(
            providers: [geminiProvider, codexProvider],
            userDefaults: defaults,
            enableAPIProviders: false
        )
        let launchAtLogin = LaunchAtLoginController()
        self.store = store
        self.launchAtLogin = launchAtLogin

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            updateStatusBarButton(
                button,
                snapshots: store.snapshots,
                selection: store.menuBarSelection,
                apiSegments: store.pinnedAPISegments
            )
        }
        self.statusItem = statusItem

        let rootView = PopoverRootView(
            store: store,
            launchAtLogin: launchAtLogin,
            onContentSizeChange: { [weak self] size, rawClampedHeight in
                self?.applyPopoverContentSize(size, rawClampedHeight: rawClampedHeight)
            },
            onQuit: { NSApp.terminate(nil) }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = hostingController
        popover.contentSize = NSSize(width: store.isAPIProvidersEnabled ? 340 : 332, height: 340)
        self.popover = popover

        Publishers.CombineLatest4(
            store.$snapshots,
            store.$apiSnapshots,
            store.$apiConfigs,
            store.$menuBarSelection
        )
            .receive(on: RunLoop.main)
            .sink { [weak self] snapshots, _, _, selection in
                guard let self, let store = self.store else { return }
                self.updateStatusBarTitle(
                    snapshots: snapshots,
                    selection: selection,
                    apiSegments: store.pinnedAPISegments
                )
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

    private func installMainMenu() {
        let mainMenu = NSMenu()
        mainMenu.addItem(NSMenuItem())

        let editMenuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverClosedAt = Date()
        if hasPendingStatusBarUpdate, let store {
            hasPendingStatusBarUpdate = false
            updateStatusBarTitle(
                snapshots: store.snapshots,
                selection: store.menuBarSelection,
                apiSegments: store.pinnedAPISegments,
                allowDefer: false
            )
        }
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
            if let store, let launchAtLogin {
                let width = store.isAPIProvidersEnabled ? 340.0 : 332.0
                let measurementController = NSHostingController(
                    rootView: PopoverRootView(
                        store: store,
                        launchAtLogin: launchAtLogin,
                        scrollable: false,
                        onQuit: {}
                    )
                )
                let fittingHeight = Double(
                    measurementController.sizeThatFits(
                        in: CGSize(width: width, height: 10_000)
                    ).height
                )
                if let preShow = PopoverLayoutMetrics.preShowMetrics(
                    fittingHeight: fittingHeight,
                    currentRawHeight: currentRawPopoverHeight
                ) {
                    popover.contentSize = NSSize(width: width, height: preShow.popoverHeight)
                    currentRawPopoverHeight = preShow.rawClampedHeight
                }
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            if let store {
                Task {
                    await store.refreshIfStale(thresholdSeconds: 30)
                }
            }
        }
    }

    private func applyPopoverContentSize(_ size: CGSize, rawClampedHeight: Double) {
        guard let popover else { return }
        guard PopoverLayoutMetrics.shouldApplyResize(
            currentHeight: currentRawPopoverHeight,
            targetHeight: rawClampedHeight
        ) else {
            return
        }

        let animate = PopoverLayoutMetrics.shouldAnimateResize(
            currentHeight: currentRawPopoverHeight,
            targetHeight: rawClampedHeight,
            isPopoverShown: popover.isShown
        )
        currentRawPopoverHeight = rawClampedHeight

        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                popover.contentSize = size
            }
        } else {
            popover.contentSize = size
        }
    }

    private func updateStatusBarTitle(
        snapshots: [ProviderID: ProviderSnapshot],
        selection: MenuBarPinSelection,
        apiSegments: [MenuBarAPISegment],
        allowDefer: Bool = true
    ) {
        guard let button = statusItem?.button else { return }
        updateStatusBarButton(
            button,
            snapshots: snapshots,
            selection: selection,
            apiSegments: apiSegments,
            allowDefer: allowDefer
        )
    }

    private func updateStatusBarButton(
        _ button: NSStatusBarButton,
        snapshots: [ProviderID: ProviderSnapshot],
        selection: MenuBarPinSelection,
        apiSegments: [MenuBarAPISegment],
        allowDefer: Bool = true
    ) {
        let nextImage = MenuBarStatusRenderer.renderImage(
            snapshots: snapshots,
            selection: selection,
            apiSegments: apiSegments
        )

        if allowDefer,
           PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
               isPopoverShown: popover?.isShown ?? false,
               currentImageWidth: button.image.map { Double($0.size.width) },
               nextImageWidth: Double(nextImage.size.width)
           ) {
            hasPendingStatusBarUpdate = true
            return
        }

        hasPendingStatusBarUpdate = false
        button.attributedTitle = NSAttributedString()
        button.image = nextImage
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(
            UsageFormatters.menuBarAccessibilityLabel(
                snapshots: snapshots,
                selection: selection,
                pinnedAPISegments: apiSegments
            )
        )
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
