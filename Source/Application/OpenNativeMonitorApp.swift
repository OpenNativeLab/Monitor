import AppKit
import Combine
import SwiftUI

@main
enum OpenNativeMonitorApp {
    @MainActor
    static func main() {
        let bundle = Bundle.main
        if CommandLine.arguments.contains("--version") {
            print(version(bundle))
            return
        }
        if CommandLine.arguments.contains("--running-version") {
            let running = otherInstances()
            if running.isEmpty { print("No running OpenNative Monitor instance visible.") }
            for item in running {
                print("\(item.pid) \(version(item.bundle)) \(item.bundle.bundlePath)")
            }
            return
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            application.run()
        }
    }

    @MainActor static func otherInstances() -> [RunningMonitorCopy] {
        guard let identifier = Bundle.main.bundleIdentifier else { return [] }
        var found = RunningMonitorCopy.currentUserCopies(matching: identifier)
        let workspace = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        for item in workspace where item.processIdentifier != ProcessInfo.processInfo.processIdentifier && !item.isTerminated {
            guard !found.contains(where: { $0.pid == item.processIdentifier }),
                  let bundle = item.bundleURL.flatMap(Bundle.init(url:)) else { continue }
            found.append(RunningMonitorCopy(pid: item.processIdentifier, bundle: bundle))
        }
        return found.sorted { $0.pid < $1.pid }
    }

    static func version(_ bundle: Bundle) -> String {
        let release = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "OpenNative Monitor"
        return "\(name) \(release) (Build \(build))"
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private lazy var monitor = Monitor()
    private let preferences = Preferences()
    private let history = HistoryStore()
    private let alerts = AlertDelivery()
    private lazy var archive = MonitoringArchive(store: history)
    private lazy var historyPage = HistoryViewModel(store: history)
    private var captureLease: CaptureLease?
    private var appMenu: NSMenu?
    private lazy var device = DeviceInfo()
    private let popover = NSPopover()
    private var dashboard: NSWindow?
    private var miniWindow: NSPanel?
    private let miniFrameName = "ParkMonitorMini"
    private var statusSignature = ""
    private var trendTime: TimeInterval?
    private var statusItem: NSStatusItem?
    private var subscriptions = Set<AnyCancellable>()
    private var lastPeerScan: TimeInterval?
    private var hadNetworkBaseline = false
    private var networkSignature: String?
    private let frameName = "ParkMonitorDashboard"

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard acquireCapture() else { return }
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        self.appMenu = appMenu
        updateAppMenu(preferences.language)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        guard let button = statusItem.button else { return }
        button.image = OpenNativeBrand.menuImage
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.font = LabeledMenuTitle.font
        button.setAccessibilityLabel("OpenNative Monitor")
        button.target = self
        button.action = #selector(togglePopover)
        popover.behavior = .transient
        popover.delegate = self

        let display = Publishers.CombineLatest4(preferences.$statusOrder, preferences.$statusMode, preferences.$language, preferences.$colorStatus)
        monitor.$state.combineLatest(display)
            .sink { [weak self] state, configuration in
                self?.updateStatusItem(state, selection: configuration.0, mode: configuration.1, lang: configuration.2, colored: configuration.3)
            }
            .store(in: &subscriptions)
        preferences.$language
            .sink { [weak self] language in
                self?.updateAppMenu(language)
                self?.miniWindow?.title = language("OpenNative Monitor 迷你监控", "OpenNative Monitor Mini")
            }
            .store(in: &subscriptions)
        preferences.$section.removeDuplicates()
            .sink { [weak self] page in self?.updateDetail(for: page) }
            .store(in: &subscriptions)
        preferences.$retention.removeDuplicates()
            .sink { [weak self] days in self?.history.updateRetention(days) }
            .store(in: &subscriptions)
        archive.$readings.sink { [weak self] readings in
            guard let self else { return }
            self.alerts.acceptDiagnostics(readings, rules: self.preferences.diagnosticRules,
                                          enabled: self.preferences.alerts.enabled, language: self.preferences.language)
        }.store(in: &subscriptions)
        preferences.$diagnosticRules.removeDuplicates()
            .sink { [weak self] in self?.archive.updateRules($0) }
            .store(in: &subscriptions)
        preferences.$alerts.removeDuplicates()
            .sink { [weak self] _ in self?.alerts.resetContinuity() }
            .store(in: &subscriptions)
        monitor.onSample = { [weak self] state in
            guard let self else { return }
            if let scan = state.applicationScanTime, scan != self.lastPeerScan {
                self.lastPeerScan = scan
                let ownBundle = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath().path
                if let identifier = Bundle.main.bundleIdentifier, state.applications?.contains(where: { item in
                    item.identity.bundleID == identifier
                        && URL(fileURLWithPath: item.id).standardizedFileURL.resolvingSymlinksInPath().path != ownBundle
                }) == true {
                    self.monitor.pause()
                    NSApp.terminate(nil)
                    return
                }
            }
            self.archive.accept(state)
            self.recordNetworkChange(state)
            if self.preferences.alerts.enabled {
                var config = self.preferences.alerts
                for kind in AlertKind.allCases where self.preferences.diagnosticRules[kind.relatedDiagnostic].notify
                    && self.preferences.diagnosticRules[kind.relatedDiagnostic].enabled {
                    config[kind].enabled = false
                }
                self.alerts.accept(state, sample: HistorySample(state: state), config: config,
                                   cadence: self.preferences.interval, language: self.preferences.language)
            }
        }
        monitor.onDiscontinuity = { [weak self] in
            self?.archive.interrupt()
            self?.alerts.resetContinuity()
        }
        monitor.onSamplingGap = { [weak self] seconds in
            let duration = seconds > 0 ? "\(Int(seconds)) s" : nil
            self?.history.recordRunEvent(.sampleGap, note: duration)
        }
        monitor.onPeripheralEvent = { [weak self] kind, title in self?.history.recordRunEvent(kind, note: title) }
        alerts.connect()
        NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
            .sink { [weak self] _ in
                guard let self, self.preferences.language == .system else { return }
                self.preferences.language = .system
            }
            .store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(systemWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(systemDidWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        preferences.$interval.removeDuplicates()
            .sink { [weak self] interval in self?.monitor.setInterval(interval) }
            .store(in: &subscriptions)
        workspace.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appExited(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        preferences.$externalHealth.removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.monitor.setDevicesVisible(self.preferences.dashboardVisible && self.preferences.section == .devices,
                                               storageHealth: enabled)
            }.store(in: &subscriptions)
        preferences.$appearance.removeDuplicates()
            .sink { [weak self] appearance in self?.applyAppearance(appearance) }
            .store(in: &subscriptions)
        monitor.resume()
        preferences.$mini.removeDuplicates()
            .sink { [weak self] configuration in self?.applyMini(configuration) }
            .store(in: &subscriptions)
        if CommandLine.arguments.contains("--dashboard") { showDashboard() }
        if CommandLine.arguments.contains("--mini") { showMini() }
    }

    private func acquireCapture() -> Bool {
        let lang = preferences.language
        do {
            captureLease = try CaptureLease(database: history.url)
        } catch {
            if let other = OpenNativeMonitorApp.otherInstances().first {
                refuseCapture(other)
            } else {
                showCaptureAlert(title: lang("未能启动采集", "Could not start monitoring"),
                                 details: lang("历史数据库的单实例锁不可用。", "The history database’s single-instance lock is unavailable.")
                                    + "\n" + error.localizedDescription)
            }
            return false
        }
        let current = OpenNativeMonitorApp.version(Bundle.main)
        if let legacy = OpenNativeMonitorApp.otherInstances().first(where: {
            OpenNativeMonitorApp.version($0.bundle) != current
        }) {
            captureLease = nil
            refuseCapture(legacy)
            return false
        }
        return true
    }

    private func refuseCapture(_ other: RunningMonitorCopy) {
        let lang = preferences.language
        let version = OpenNativeMonitorApp.version(other.bundle)
        showCaptureAlert(title: lang("OpenNative Monitor 已在运行", "OpenNative Monitor is already running"),
                         details: version + "\n" + other.bundle.bundlePath + "\n" +
                            lang("退出这个版本后再启动另一版本。", "Quit this version before starting another version."))
    }

    private func showCaptureAlert(title: String, details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: preferences.language("退出本次启动", "Close this launch"))
        alert.runModal()
        NSApp.terminate(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let dashboard {
            if dashboard.isMiniaturized { dashboard.deminiaturize(nil) }
            dashboard.makeKeyAndOrderFront(nil)
        } else {
            showDashboard()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if captureLease != nil {
            monitor.pause()
            history.finish()
            captureLease = nil
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        alerts.refresh()
        updateDetail(for: preferences.section)
    }

    func applicationDidHide(_ notification: Notification) { updateDetail(for: preferences.section) }
    func applicationDidUnhide(_ notification: Notification) { updateDetail(for: preferences.section) }

    @objc private func systemWillSleep(_ notification: Notification) {
        history.recordRunEvent(.sleep)
        monitor.willSleep()
    }

    @objc private func systemDidWake(_ notification: Notification) {
        history.recordRunEvent(.wake)
        monitor.didWake()
    }

    @objc private func appLaunched(_ notification: Notification) {
        if let other = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           other.bundleIdentifier == Bundle.main.bundleIdentifier,
           other.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           other.bundleURL.flatMap(Bundle.init(url:)).map(OpenNativeMonitorApp.version) !=
              OpenNativeMonitorApp.version(Bundle.main) {
            // An older executable may not take the cooperative lock. Yield when another release appears.
            monitor.pause()
            NSApp.terminate(nil)
            return
        }
        recordApplication(notification, kind: .appLaunch)
    }
    @objc private func appExited(_ notification: Notification) { recordApplication(notification, kind: .appExit) }

    @objc private func screensChanged(_ notification: Notification) {
        monitor.refreshDevices()
        if popover.isShown { popover.close() }
        if let miniWindow { fitMini(miniWindow) }
    }

    private func recordApplication(_ notification: Notification, kind: RunEventKind) {
        guard preferences.logApplications,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let title = app.localizedName, !title.isEmpty else { return }
        history.recordRunEvent(kind, note: title, app: app.bundleURL?.path)
    }

    private func recordNetworkChange(_ state: MonitorState) {
        guard let connection = state.connection, let interfaces = state.interfaces else { return }
        let signature = ([connection.interface ?? "—"] + interfaces).joined(separator: ", ")
        if hadNetworkBaseline, let networkSignature, networkSignature != signature {
            history.recordRunEvent(.interfaceChange, note: networkSignature + " → " + signature)
        }
        hadNetworkBaseline = true
        networkSignature = signature
    }

    private func updateAppMenu(_ lang: AppLanguage) {
        guard let appMenu else { return }
        appMenu.removeAllItems()
        appMenu.addItem(withTitle: lang("打开完整看板", "Open dashboard"), action: #selector(showDashboard), keyEquivalent: "1").target = self
        appMenu.addItem(withTitle: lang("打开迷你监控", "Open mini monitor"), action: #selector(showMini), keyEquivalent: "2").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: lang("关于 OpenNative Monitor", "About OpenNative Monitor"), action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: lang("设置…", "Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: lang("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: lang("退出 OpenNative Monitor", "Quit OpenNative Monitor"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.close()
        } else if let button = statusItem?.button {
            let screen = button.window?.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 820, height: 700)
            let anchor = button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) }
                ?? CGRect(x: visible.midX, y: visible.maxY, width: 1, height: 1)
            let size = preferences.menuSize.contentSize(visible: visible, anchor: anchor)
            let controller = NSHostingController(rootView: MonitorPanel(
                monitor: monitor, preferences: preferences, size: size, device: device, archive: archive, store: history,
                openDashboard: { [weak self] in self?.showDashboard() },
                openMini: { [weak self] in self?.showMini() },
                openSettings: { [weak self] in self?.showSettings() }
            ))
            controller.sizingOptions = []
            popover.contentViewController = controller
            popover.contentSize = size
            applyAppearance(preferences.appearance)
            let below = anchor.minY - visible.minY
            let above = visible.maxY - anchor.maxY
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: below >= above ? .minY : .maxY)
            controller.view.window?.makeKey()
            button.highlight(true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem?.button?.highlight(false)
        popover.contentViewController = nil
    }

    @objc private func showSettings() {
        preferences.section = .settings
        showDashboard()
    }

    @objc private func showAbout() {
        preferences.section = .about
        showDashboard()
    }

    @objc private func showMini() {
        if popover.isShown { popover.close() }
        let panel: NSPanel
        if let miniWindow {
            panel = miniWindow
        } else {
            let size = miniSize(preferences.mini)
            panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
            panel.title = preferences.language("OpenNative Monitor 迷你监控", "OpenNative Monitor Mini")
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = false
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.contentMinSize = NSSize(width: 155, height: 86)
            panel.delegate = self
            let controller = NSHostingController(rootView: MiniMonitorView(monitor: monitor, preferences: preferences,
                openDashboard: { [weak self] in self?.showDashboard() }))
            controller.sizingOptions = []
            panel.contentViewController = controller
            panel.center()
            panel.setFrameUsingName(miniFrameName)
            panel.setFrameAutosaveName(miniFrameName)
            fitMini(panel)
            miniWindow = panel
            applyMini(preferences.mini)
            applyAppearance(preferences.appearance)
        }
        NSApp.setActivationPolicy(.regular)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
        activate()
        updateDetail(for: preferences.section)
    }

    private func miniSize(_ configuration: MiniConfiguration) -> NSSize {
        let trendHeight: CGFloat = configuration.trend ? 64 : 0
        if configuration.layout == .strip {
            return NSSize(width: min(620, max(210, CGFloat(configuration.metrics.count) * 81 + 15)), height: 90 + trendHeight)
        }
        if configuration.layout == .grid {
            return NSSize(width: 244, height: CGFloat((configuration.metrics.count + 1) / 2) * 51 + 44 + trendHeight)
        }
        if configuration.layout == .vertical {
            return NSSize(width: 220, height: min(560, CGFloat(configuration.metrics.count) * 38 + 44 + trendHeight))
        }
        let columns = min(5, configuration.metrics.count)
        let rows = (configuration.metrics.count + columns - 1) / columns
        return NSSize(width: max(185, CGFloat(columns) * 105 + 18), height: CGFloat(rows) * 54 + 43 + trendHeight)
    }

    private func applyMini(_ configuration: MiniConfiguration) {
        guard let miniWindow else { return }
        miniWindow.level = configuration.floats ? .floating : .normal
        miniWindow.alphaValue = configuration.alpha
        if configuration.layout != preferences.mini.layout || configuration.trend != preferences.mini.trend {
            let proposed = miniWindow.frameRect(forContentRect: NSRect(origin: .zero, size: miniSize(configuration)))
            let upperLeft = NSPoint(x: miniWindow.frame.minX, y: miniWindow.frame.maxY)
            var rect = NSRect(x: upperLeft.x, y: upperLeft.y - proposed.height, width: proposed.width, height: proposed.height)
            rect = WindowPlacement.fit(rect, displays: NSScreen.screens.map(\.visibleFrame), fallback: NSScreen.main?.visibleFrame)
            miniWindow.setFrame(rect, display: true)
        }
    }

    private func fitMini(_ window: NSWindow) {
        let next = WindowPlacement.fit(window.frame, displays: NSScreen.screens.map(\.visibleFrame),
                                       fallback: NSScreen.main?.visibleFrame)
        if next != window.frame { window.setFrame(next, display: true) }
    }

    @objc private func showDashboard() {
        if popover.isShown { popover.close() }
        let window: NSWindow
        if let dashboard {
            window = dashboard
        } else {
            let size = defaultWindowSize()
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
            window.title = "OpenNative Monitor"
            window.contentMinSize = NSSize(width: 570, height: 380)
            window.isReleasedWhenClosed = false
            window.delegate = self
            let controller = NSHostingController(rootView: DashboardView(monitor: monitor, preferences: preferences,
                device: device, history: historyPage, delivery: alerts, archive: archive, store: history,
                resetWindow: { [weak self] in self?.resetWindowFrame() }, openMini: { [weak self] in self?.showMini() }))
            controller.sizingOptions = []
            window.contentViewController = controller
            window.setContentSize(size)
            window.center()
            window.setFrameUsingName(frameName)
            window.setFrameAutosaveName(frameName)
            dashboard = window
            applyAppearance(preferences.appearance)
        }
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        activate()
        updateDetail(for: preferences.section)
    }

    private func activate() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === miniWindow {
            window.saveFrame(usingName: miniFrameName)
            miniWindow = nil
            preferences.miniVisible = false
            if dashboard == nil { NSApp.setActivationPolicy(.accessory) }
            return
        }
        guard window === dashboard else { return }
        dashboard?.saveFrame(usingName: frameName)
        preferences.dashboardVisible = false
        monitor.setDashboardVisible(false)
        dashboard = nil
        if miniWindow == nil { NSApp.setActivationPolicy(.accessory) }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        updateDetail(for: preferences.section)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        updateDetail(for: preferences.section)
    }

    private func updateDetail(for page: DashboardSection) {
        let visible = dashboard?.isVisible == true && dashboard?.isMiniaturized == false && !NSApp.isHidden
        if preferences.dashboardVisible != visible { preferences.dashboardVisible = visible }
        let miniVisible = miniWindow?.isVisible == true && miniWindow?.isMiniaturized == false && !NSApp.isHidden
        if preferences.miniVisible != miniVisible { preferences.miniVisible = miniVisible }
        monitor.setDashboardVisible(visible && page.liveDetail)
        monitor.setDevicesVisible(visible && page == .devices, storageHealth: preferences.externalHealth)
    }

    private func applyAppearance(_ appearance: DashboardAppearance) {
        let resolved: NSAppearance? = switch appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        popover.appearance = resolved
        dashboard?.appearance = resolved
        miniWindow?.appearance = resolved
    }

    private func defaultWindowSize() -> NSSize {
        let frame = (dashboard?.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1200, height: 860)
        return NSSize(width: min(1160, max(570, frame.width - 28)), height: min(800, max(380, frame.height - 40)))
    }

    private func resetWindowFrame() {
        guard let dashboard else { return }
        NSWindow.removeFrame(usingName: frameName)
        dashboard.setContentSize(defaultWindowSize())
        dashboard.center()
        dashboard.saveFrame(usingName: frameName)
    }

    private func updateStatusItem(_ state: MonitorState, selection: [StatusMetric], mode: StatusMode,
                                  lang: AppLanguage, colored: Bool) {
        guard let statusItem, let button = statusItem.button else { return }
        let items = mode.items(inOrder: selection)
        let compact = mode == .standard || mode == .trend || mode == .sensors || mode == .labeled
        let readings = items.map { item in
            let value = state.isPaused ? "—" : item.menuValue(in: state, language: lang, compact: compact)
            return mode == .sensors ? item.symbol + " " + value.replacingOccurrences(of: " ", with: "") : value
        }
        let running = state.isPaused ? lang("已暂停", "Paused") : lang("监控中", "Monitoring")
        let details = items.map { "\($0.title(lang)) \(state.isPaused ? lang.unavailable : $0.value(in: state, language: lang, compact: true))" } + [running]
        let tooltip = details.joined(separator: " · ")
        if button.toolTip != tooltip {
            button.toolTip = tooltip
            button.setAccessibilityValue(tooltip)
        }
        let signature = ([mode.rawValue, String(colored)] + items.map(\.rawValue) + readings).joined(separator: "|")
        let refreshTrend = mode == .trend && state.time.map { current in
            trendTime.map { current - $0 >= 2.8 || current < $0 } ?? true
        } == true
        guard signature != statusSignature || refreshTrend else { return }
        statusSignature = signature

        let brandImage = OpenNativeBrand.menuImage
        let length = mode == .labeled
            ? LabeledMenuTitle.statusLength(iconWidth: brandImage?.size.width ?? 0)
            : NSStatusItem.variableLength
        if statusItem.length != length { statusItem.length = length }

        if mode == .labeled {
            button.image = brandImage
            let accent: ((StatusMetric) -> NSColor)? = colored ? { metric in Self.statusAccent(metric) } : nil
            button.attributedTitle = LabeledMenuTitle.make(items: items, readings: readings, accent: accent)
            return
        }

        if mode == .trend {
            button.title = readings.first ?? "—"
            if refreshTrend || trendTime == nil {
                trendTime = state.time
                trendImage = Self.sparkline(state)
            }
            button.image = trendImage
            return
        }

        button.image = mode == .standard ? brandImage : nil
        let label = NSMutableAttributedString(string: "")
        let font = button.font ?? NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        for (index, item) in items.enumerated() {
            let chunk = NSMutableAttributedString(string: index == 0 ? "" : "  ", attributes: [.font: font])
            if mode == .standard, let icon = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .medium)) {
                let attachment = NSTextAttachment()
                attachment.image = icon
                attachment.bounds = NSRect(x: 0, y: -1, width: 11, height: 11)
                chunk.append(NSAttributedString(attachment: attachment))
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if colored { attributes[.foregroundColor] = Self.statusAccent(item) }
            let reading = state.isPaused && mode != .standard && mode != .sensors && !item.symbol.isEmpty
                ? item.symbol + " —" : readings[index]
            chunk.append(NSAttributedString(string: (mode == .standard ? " " : "") + reading, attributes: attributes))
            if label.length > 0 && label.size().width + chunk.size().width > 212 { break }
            label.append(chunk)
        }
        if label.length == 0 { button.image = brandImage }
        button.attributedTitle = label
    }

    private static func statusAccent(_ item: StatusMetric) -> NSColor {
        let light: NSColor
        let dark: NSColor
        switch item {
        case .cpu, .network, .download, .disk:
            light = .init(srgbRed: 0.04, green: 0.32, blue: 0.64, alpha: 1)
            dark = .init(srgbRed: 0.54, green: 0.83, blue: 1, alpha: 1)
        case .gpu, .upload:
            light = .init(srgbRed: 0.36, green: 0.20, blue: 0.61, alpha: 1)
            dark = .init(srgbRed: 0.82, green: 0.73, blue: 1, alpha: 1)
        case .memory:
            light = .init(srgbRed: 0.02, green: 0.36, blue: 0.24, alpha: 1)
            dark = .init(srgbRed: 0.52, green: 0.95, blue: 0.77, alpha: 1)
        default:
            light = .init(srgbRed: 0.56, green: 0.29, blue: 0.04, alpha: 1)
            dark = .init(srgbRed: 1, green: 0.81, blue: 0.53, alpha: 1)
        }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    private var trendImage: NSImage?

    private static func sparkline(_ state: MonitorState) -> NSImage {
        let end = state.time ?? 0
        let width = 28.0
        let range = 45.0
        let history = state.history.filter { end - $0.time <= range }
        let image = NSImage(size: NSSize(width: width, height: 13), flipped: false) { _ in
            let path = NSBezierPath()
            var previous: Int?
            NSColor.black.setStroke()
            NSColor.black.setFill()
            for sample in history {
                guard let value = sample.cpu else { previous = nil; continue }
                let x = 1 + (width - 2) * (1 - (end - sample.time) / range)
                let point = NSPoint(x: x, y: 1 + min(1, max(0, value)) * 11)
                if previous == sample.segment {
                    path.line(to: point)
                } else {
                    path.move(to: point)
                    NSBezierPath(ovalIn: NSRect(x: x - 0.65, y: point.y - 0.65, width: 1.3, height: 1.3)).fill()
                }
                previous = sample.segment
            }
            path.lineWidth = 1.15
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
