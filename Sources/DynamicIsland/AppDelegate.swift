import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = NotchViewModel()
    let prefs = Preferences.shared
    let clipboard = ClipboardManager()
    let shelf = ShelfManager()
    let music = MusicManager()
    let network = NetworkMonitor()
    let stats = SystemStats()
    let power = PowerMonitor()
    let timers = TimerCenter()
    let habits = HabitStore()
    let notes = NotesStore()
    let shortcuts = AppShortcutsStore()
    let calendar = CalendarManager()
    let camera = CameraManager()
    let browser = BrowserModel()

    private lazy var picker = ClipboardPicker(clipboard: clipboard, vm: viewModel)
    private lazy var activities = ActivityCenter(music: music, timers: timers, calendar: calendar, power: power)
    private var windowController: NotchWindowController?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        let controller = NotchWindowController(
            viewModel: viewModel, activities: activities, music: music, rootView: makeRootView()
        )
        controller.onKey = { [weak self] event in
            guard let self, self.viewModel.activeTab == .clipboard else { return false }
            return self.picker.handle(event)
        }
        windowController = controller
        // Uygulama kapalıyken dolmuş bir süre varsa şimdi söylenir.
        timers.settle()
        setupStatusItem()
        bindShortcuts()
        showWelcomeIfNeeded()
    }

    private func makeRootView() -> some View {
        NotchRootView(
            onShelved: { [activities] count in if count > 0 { activities.announce(.shelved(count)) } },
            dismissAlert: { [activities] in activities.dismissAlert() }
        )
        .environmentObject(viewModel)
        .environmentObject(prefs)
        .environmentObject(clipboard)
        .environmentObject(picker)
        .environmentObject(shelf)
        .environmentObject(music)
        .environmentObject(network)
        .environmentObject(stats)
        .environmentObject(power)
        .environmentObject(timers)
        .environmentObject(habits)
        .environmentObject(notes)
        .environmentObject(shortcuts)
        .environmentObject(calendar)
        .environmentObject(camera)
        .environmentObject(browser)
    }

    /// Uygulama çalışırken yeniden açıldı. Kalabalık menü çubuğunda macOS simgeyi
    /// gizleyebilir; ayarlara ve çıkışa giden yol her zaman açık kalsın.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        UndoCenter.shared.settle()
        notes.commitEditing()
        if prefs.clearShelfOnQuit { shelf.clearNow() }
    }

    // MARK: - Kısayollar

    private func bindShortcuts() {
        let center = ShortcutCenter.shared
        prefs.$islandKey.removeDuplicates()
            .sink { [weak self] in center.bind(.island, to: $0) { self?.toggleIsland(tab: nil) } }
            .store(in: &cancellables)
        prefs.$clipboardKey.removeDuplicates()
            .sink { [weak self] in center.bind(.clipboard, to: $0) { self?.toggleIsland(tab: .clipboard) } }
            .store(in: &cancellables)
    }

    /// Aynı kısayol açar ve kapatır; başka sekme açıkken o sekmeye geçirir.
    private func toggleIsland(tab: IslandTab?) {
        if viewModel.isOpen, tab == nil || viewModel.activeTab == tab {
            viewModel.collapseNow()
        } else {
            windowController?.unhide()
            viewModel.expand(tab: tab, by: .keyboard)
        }
    }

    // MARK: - Menü çubuğu

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = LogoShape.templateImage(height: 17)
        item.button?.setAccessibilityLabel("Dynamic Island")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc private func openIsland() { toggleIsland(tab: nil) }
    @objc private func openClipboard() { toggleIsland(tab: .clipboard) }

    @objc private func toggleHidden() {
        guard let windowController else { return }
        windowController.isHidden ? windowController.unhide() : windowController.hide(for: 3600)
    }

    // MARK: - Pencereler

    /// Menü çubuğu uygulaması açılışta pencere göstermez; ilk çalıştırmada uygulamanın
    /// çalıştığı fark edilmeyebilir. Tek seferlik karşılama adanın yerini öğretir.
    private func showWelcomeIfNeeded() {
        let key = "pref.hasSeenWelcome"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)

        let content = WelcomeView { [weak self] in
            guard let self else { return }
            self.welcomeWindow?.close()
            // Adanın yerini bir kez göster; dokunulmazsa kendiliğinden kapanır.
            self.viewModel.preview(tab: .home, for: 4)
        }
        welcomeWindow = present(content, title: "Hoş Geldiniz")
        welcomeWindow?.center()
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window = present(SettingsView(), title: "Dynamic Island Ayarları")
            // Panel boyutu ayarlanırken ada önizlemesi pencerenin üstünü örtmesin.
            window.center()
            if let visible = window.screen?.visibleFrame { window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.minY + 24)) }
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func present(_ content: some View, title: String) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(
            rootView: content
                .environmentObject(viewModel).environmentObject(prefs).environmentObject(shelf)
                .environmentObject(clipboard).environmentObject(calendar)
                .environment(\.locale, Format.locale)
        ))
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return window
    }
}

extension AppDelegate: NSMenuDelegate {
    /// Kısayollar ve gizlilik durumu değişebildiği için menü her açılışta kurulur.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, combo: KeyCombo? = nil, target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: combo?.menuKey ?? "")
            item.keyEquivalentModifierMask = combo?.menuModifiers ?? []
            item.target = target ?? self
            menu.addItem(item)
        }
        add("Adayı Aç", #selector(openIsland), combo: prefs.islandKey)
        if prefs.isTabEnabled(.clipboard) { add("Panoyu Aç", #selector(openClipboard), combo: prefs.clipboardKey) }
        add(windowController?.isHidden == true ? "Yeniden Göster" : "1 Saat Gizle", #selector(toggleHidden))
        menu.addItem(.separator())
        add("Ayarlar…", #selector(openSettings))
        menu.addItem(.separator())
        add("Çıkış", #selector(NSApplication.terminate(_:)), target: NSApp)
    }
}

extension AppDelegate: NSWindowDelegate {
    /// Kapanan pencere içeriğiyle birlikte bırakılır; gizli penceredeki canlı parçalar
    /// çalışmayı sürdürmesin.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow { settingsWindow = nil }
        if window === welcomeWindow { welcomeWindow = nil }
    }
}
