import AppKit

/// Builds and maintains the menu-bar presence, directly in the system menu
/// bar -- not a dropdown, not a custom window. All workspace numbers live in
/// ONE status item (drawn by WorkspaceStripView) so that no other menu-bar
/// item can sit between them. A separate, small status item provides the
/// optional Refresh / Open Configuration / Launch at Login / Quit menu.
///
/// Layout: on a notched MacBook display, only a small fixed number of
/// workspaces are shown, as a contiguous window of the full workspace list
/// centered on whichever one is active (see NotchLayout).
final class WorkspaceStatusBarController {
    /// Created once, on the first non-empty update, and then only resized
    /// and redrawn -- never recreated, so it stays where macOS (or the
    /// user, via Cmd-drag) put it.
    private var stripItem: NSStatusItem?
    private var stripView: WorkspaceStripView?
    private var menuItem: NSStatusItem?
    private var configuration: Configuration
    private var allWorkspaces: [String] = []
    private var currentWorkspace: String?
    private var isReachable = false
    private let onSelect: (String) -> Void
    private let onRefresh: () -> Void
    private let loginItemManager: LoginItemManager

    /// Comfortable padding the active-workspace badge wants around its
    /// digit at the *auto-sized* default -- used only when
    /// `fixedItemWidth` isn't set. Once you set an explicit width, this
    /// plays no part at all.
    private static let defaultBadgePadding: CGFloat = 10

    /// Natural (auto-sized) visual size of the digit/badge: font-size
    /// plus the default padding above.
    private var naturalBadgeDiameter: CGFloat {
        CGFloat(configuration.fontSize) + Self.defaultBadgePadding
    }

    /// Width of each workspace's slot in the strip. If `fixedItemWidth` is
    /// set in config.toml, that's used exactly as given. Otherwise it is
    /// `naturalBadgeDiameter` plus `spacing` added on each side.
    private var slotWidth: CGFloat {
        if let fixed = configuration.fixedItemWidth {
            return CGFloat(fixed)
        }
        return naturalBadgeDiameter + CGFloat(configuration.spacing) * 2
    }

    init(configuration: Configuration, loginItemManager: LoginItemManager, onSelect: @escaping (String) -> Void, onRefresh: @escaping () -> Void) {
        self.configuration = configuration
        self.loginItemManager = loginItemManager
        self.onSelect = onSelect
        self.onRefresh = onRefresh
    }

    /// Creates the menu item and observes screen changes. Call once at launch.
    private var isScreenObserverRegistered = false

    func build() {
        buildMenuItemIfNeeded()
        guard !isScreenObserverRegistered else { return }
        isScreenObserverRegistered = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    /// Applies a full new state: workspace list, focused workspace, and
    /// reachability.
    func update(workspaces: [String], currentWorkspace: String?, reachable: Bool) {
        self.allWorkspaces = workspaces
        self.currentWorkspace = currentWorkspace
        self.isReachable = reachable
        render()
    }

    /// Re-reads configuration (e.g. after "Refresh") and redraws.
    func applyConfiguration(_ configuration: Configuration) {
        self.configuration = configuration
        render()
    }

    @objc private func screenParametersChanged() {
        render()
    }

    private var visibleNames: [String] {
        guard !allWorkspaces.isEmpty else { return [] }
        let activeIndex = currentWorkspace.flatMap { allWorkspaces.firstIndex(of: $0) }
        let count = NotchLayout.visibleCount(
            configuredMax: configuration.maxVisibleWorkspaces,
            totalCount: allWorkspaces.count
        )
        let range = NotchLayout.window(totalCount: allWorkspaces.count, activeIndex: activeIndex, count: count)
        return Array(allWorkspaces[range])
    }

    /// Resizes the strip to fit the visible workspaces and hands it the
    /// current state to draw.
    private func render() {
        let names = visibleNames
        guard stripItem != nil || !names.isEmpty else { return }
        let (item, view) = stripItemAndView()

        item.length = CGFloat(names.count) * slotWidth
        if let button = item.button {
            view.frame = button.bounds
        }
        view.content = WorkspaceStripView.Content(
            names: names,
            activeName: currentWorkspace,
            isReachable: isReachable,
            slotWidth: slotWidth,
            fontSize: CGFloat(configuration.fontSize),
            badgeSide: naturalBadgeDiameter
        )
    }

    /// The menu item is created first (in `build()`), so macOS places this
    /// later one to its left.
    private func stripItemAndView() -> (NSStatusItem, WorkspaceStripView) {
        if let stripItem, let stripView {
            return (stripItem, stripView)
        }
        let item = NSStatusBar.system.statusItem(withLength: 0)
        let view = WorkspaceStripView(frame: item.button?.bounds ?? .zero)
        view.autoresizingMask = [.width, .height]
        view.onSelect = { [weak self] name in
            self?.onSelect(name)
        }
        item.button?.addSubview(view)
        stripItem = item
        stripView = view
        return (item, view)
    }

    private func buildMenuItemIfNeeded() {
        guard menuItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "square.grid.3x3", accessibilityDescription: "AeroSpace Menu Bar")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh", action: #selector(refreshTapped), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Configuration", action: #selector(openConfigTapped), keyEquivalent: "").target = self
        menu.addItem(NSMenuItem.separator())

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = loginItemManager.isEnabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit AeroBar", action: #selector(quitTapped), keyEquivalent: "q").target = self

        item.menu = menu
        menuItem = item
    }

    @objc private func refreshTapped() {
        Log.ui.info("User requested manual refresh")
        onRefresh()
    }

    @objc private func openConfigTapped() {
        Configuration.ensureConfigFileExists()
        NSWorkspace.shared.open(Configuration.configFileURL)
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        do {
            if loginItemManager.isEnabled {
                try loginItemManager.disable()
                sender.state = .off
            } else {
                try loginItemManager.enable()
                sender.state = .on
            }
        } catch {
            Log.login.error("Failed to toggle Launch at Login: \(String(describing: error), privacy: .public)")
        }
    }

    @objc private func quitTapped() {
        NSApp.terminate(nil)
    }
}
