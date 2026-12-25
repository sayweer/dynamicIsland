import AppKit
import Combine
import SwiftUI

/// Kenarlıksız, saydam, her zaman üstte duran panel. Pencere hep en büyük hâlin boyutundadır;
/// aç/kapa yalnız içindeki şekli değiştirir. Tıklamalar ada şekliyle sınırlıdır
/// (`NotchHostingView.hitTest`), saydam alan alttaki pencerelere geçirir.
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // .statusBar(25) menü çubuğu öğeleriyle aynı katman; +8 durum öğeleriyle
        // z-sırası çekişmesini önler.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 8)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Ada her zaman siyahtır; Açık Mod'da sistem denetimleri siyah üstüne siyah çizilmesin.
        appearance = NSAppearance(named: .darkAqua)
        allowsToolTipsWhenApplicationIsInactive = true
        // Tıklamak klavyeyi adaya çekmesin: panel yalnızca bir yazı alanına tıklanınca
        // anahtar pencere olur. Yoksa panodan öğe seçtikten sonra basılan ⌘V adaya gider,
        // kullanıcının yazdığı belgeye değil.
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Ada şeklinin DIŞINDA nil döndürerek saydam alanların fareyi alta geçirmesini sağlar.
/// Aç/kapa hover'ı burada DEĞİL: tek kaynak NotchWindowController'daki mouseMoved
/// monitörüdür, ikinci bir kaynak titreme üretiyordu.
final class NotchHostingView: NSHostingView<AnyView> {
    /// Adanın bu görünümün koordinatındaki dikdörtgeni.
    var islandRect: (() -> CGRect)?
    /// `true` dönerse kaydırma tüketilmiştir.
    var onScroll: ((NSEvent) -> Bool)?

    /// SwiftUI düğmeleri klavye istemez; isteyen yazı alanları bunu kendileri bildirir.
    override var needsPanelToBecomeKey: Bool { false }
    /// İlk tıklama paneli uyandırmakla harcanmasın, düğmeye ulaşsın.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let rect = islandRect?() else { return super.hitTest(point) }
        // point superview koordinatında gelir; ada dikdörtgeni self koordinatında.
        let local = convert(point, from: superview)
        return rect.contains(local) ? super.hitTest(point) : nil
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) != true { super.scrollWheel(with: event) }
    }
}

/// Adayı taşıyan boş görünüm; adanın dışına düşen tıklama alttaki uygulamaya geçer.
private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

@MainActor
final class NotchWindowController {
    let panel = NotchPanel()

    private let viewModel: NotchViewModel
    private let activities: ActivityCenter
    private let music: MusicManager
    private let hosting: NotchHostingView
    private let hold: IslandHold
    private let dragWatcher = FileDragWatcher()
    private let prefs = Preferences.shared

    private var screen: NSScreen?
    private var intent = HoverIntent()
    private var swipe = SwipeRecognizer()
    private var openWork: DispatchWorkItem?
    private var wakeWork: DispatchWorkItem?
    /// İmleç kapalı adanın tetik bölgesinde mi; yalnız değişimde iş yapılır.
    private var isInTrigger = false
    /// Ada imleç üzerindeyken kapatıldıysa, imleç bir kez çıkmadan yeniden açılmaz.
    private var isSuppressed = false
    /// Sekme değişip panel kısalınca imleç bir an dışarıda kalabilir; eski alan bekletilir.
    private var graceRect: CGRect?
    private var escapeKey: UInt32?
    private var isFullScreen = false
    private var hiddenUntil: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private nonisolated(unsafe) var monitors: [Any] = []

    /// Panel klavye odağındayken basılan tuşlar; `true` dönerse tuş tüketilmiştir.
    var onKey: ((NSEvent) -> Bool)?
    /// İmlecin ekrandaki yeri. Testler gerçek fareyi oynatmadan kendi konumlarını verir.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// Ekran tam ekran bir uygulama mı gösteriyor? Testler kendi yanıtını verir.
    var isShowingFullScreen: (NSScreen) -> Bool = FullScreenSpaces.isActive(on:)

    init(viewModel: NotchViewModel, activities: ActivityCenter, music: MusicManager, rootView: some View) {
        self.viewModel = viewModel
        self.activities = activities
        self.music = music
        hosting = NotchHostingView(rootView: AnyView(rootView))
        hold = IslandHold(panel: panel)

        hosting.wantsLayer = true
        hosting.islandRect = { [weak self] in self?.islandRect() ?? .zero }
        hosting.onScroll = { [weak self] in self?.scrolled($0) ?? false }
        // Pencerenin doğrudan içeriği olan bir NSHostingView, macOS 27'de pencereyi kendi
        // ölçüsüne çekmeye çalışırken çökebiliyor. Boyutu biz yönetiyoruz: ölçüm kapalı,
        // arada düz bir görünüm var.
        hosting.sizingOptions = []
        let container = PassthroughView(frame: NSRect(origin: .zero, size: panel.frame.size))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container

        viewModel.shouldHoldOpen = { [weak self] in self?.hold.shouldHold() ?? false }
        hold.onRelease = { [weak viewModel] in viewModel?.collapse(afterDelay: 1.2) }
        activities.onChange = { [weak viewModel] in viewModel?.show(closed: $0, alert: $1) }

        applyFrame()
        activities.refresh()
        observe()
        installMonitors()
    }

    deinit { monitors.forEach(NSEvent.removeMonitor) }

    private func observe() {
        // `@Published` değeri yazılmadan haber verir; eski ve yeni hâl yan yana gelir.
        viewModel.$presentation
            .removeDuplicates()
            .scan((IslandPresentation.rest, IslandPresentation.rest)) { ($0.1, $1) }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.presentationChanged(from: $0, to: $1) }
            .store(in: &cancellables)
        viewModel.$activeTab
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, self.viewModel.isOpen else { return }
                self.graceRect = self.screenRect(self.viewModel.islandBody)
            }
            .store(in: &cancellables)

        let center = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        Publishers.Merge3(
            center.publisher(for: NSApplication.didChangeScreenParametersNotification),
            // Uyanınca ekran parametresi değişmese de geometri bayatlayabiliyor.
            workspace.publisher(for: NSWorkspace.didWakeNotification),
            // Tam ekrana girmek ve çıkmak da alan değiştirir.
            workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.applyFrame() }
        .store(in: &cancellables)

        // Geometriyi etkileyen tercihler. Değer yazıldıktan sonra okumak için bir tur beklenir.
        prefs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.applyFrame() }
            .store(in: &cancellables)
    }

    /// TEK hover kaynağı: global + local mouseMoved ve ekran koordinatında dikdörtgen testi.
    /// Accessory uygulamada, anahtar olmayan panelde, başka uygulama öndeyken de çalışır;
    /// SwiftUI `.onHover` o durumda olay teslim etmiyor.
    private func installMonitors() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved]
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.pointerMoved(at: time) }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { [weak self] event in
            let time = event.timestamp, moved = event.type == .mouseMoved
            MainActor.assumeIsolated {
                // Kaydırınca imlecin altındaki satır değişir; hover vurgusu ona uysun.
                guard let self else { return }
                moved ? self.pointerMoved(at: time) : PointerFeed.shared.send(self.pointer())
            }
            return event
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.viewModel.isOpen, !self.viewModel.isPinned else { return }
                self.viewModel.collapseNow()
            }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.panel.isKeyWindow, self.viewModel.isOpen else { return false }
                return self.handleKey(event)
            }
            return handled ? nil : event
        } as Any)
        dragWatcher.onMove = { [weak self] in self?.fileDragged(to: $0) }
        viewModel.onDropExit = { [weak self] in self?.checkDropExit() }
        viewModel.onKeyboardNeeded = { [weak self] in self?.panel.makeKeyAndOrderFront(nil) }
        viewModel.contains = { [weak self] point in
            guard let self else { return true }
            return self.screenRect(self.viewModel.islandBody).contains(point)
        }
    }

    // MARK: - Hâl değişimi

    private func presentationChanged(from old: IslandPresentation, to new: IslandPresentation) {
        guard old != new else { return }
        openWork?.cancel()
        if new == .open {
            viewModel.isPointerInside = keepRect().contains(pointer())
            activities.clearAlert()
            // ESC, panel odakta olmasa da adayı kapatsın. Kayıt yalnız ada açıkken durur;
            // aksi hâlde ESC bütün Mac'te çalışmaz olurdu.
            escapeKey = escapeKey ?? HotKeyCenter.shared.register(.escape) { [weak self] in
                guard let self, !self.hold.dismissMenu() else { return }
                self.viewModel.collapseNow()
            }
            if viewModel.openReason == .keyboard { panel.makeKeyAndOrderFront(nil) }
        } else {
            HotKeyCenter.shared.unregister(escapeKey)
            escapeKey = nil
            graceRect = nil
        }
        if old == .open {
            releaseKeyboard()
            viewModel.isPointerInside = false
            isInTrigger = triggerRect().contains(pointer())
            isSuppressed = isInTrigger
            // Tam ekranda gizliyken kısayolla açılan ada, kapanınca yeniden gizlensin.
            applyFrame()
        }
        if old == .peek { activities.isAlertHeld = false }
    }

    /// Ada kapanırken klavye hâlâ paneldeyse kullanıcının önceki penceresine geri verilir.
    /// Panel etkin olmayan bir uygulamaya ait; odağı bırakmasının tek yolu bir an gizlenmektir.
    private func releaseKeyboard() {
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let number = Int(event.charactersIgnoringModifiers ?? ""),
           prefs.visibleTabs.indices.contains(number - 1), viewModel.activeTab != .clipboard {
            viewModel.select(prefs.visibleTabs[number - 1])
            return true
        }
        return onKey?(event) ?? false
    }

    // MARK: - İmleç

    /// Gövdenin ekran koordinatındaki yeri (sol alt köken, `NSEvent.mouseLocation` ile aynı).
    private func screenRect(_ body: IslandLayout.Body) -> CGRect {
        let frame = panel.frame
        return CGRect(
            x: frame.midX - body.width / 2 + body.offsetX, y: frame.maxY - body.height,
            width: body.width, height: body.height
        )
    }

    private func islandRect() -> CGRect {
        let body = viewModel.islandBody, bounds = hosting.bounds
        return CGRect(
            x: (bounds.width - body.width) / 2 + body.offsetX,
            y: hosting.isFlipped ? 0 : bounds.height - body.height,
            width: body.width, height: body.height
        )
    }

    /// Kapalı adayı açan bölge: adanın kendisi ve dar bir pay. İmleç ekranın en üstüne
    /// dayandığında da içeride sayılır.
    private func triggerRect() -> CGRect { padded(screenRect(viewModel.closedBody), dx: 4, bottom: 4) }

    /// Açık adayı açık tutan bölge. Tetik bölgesinden çok daha geniştir; sınırda gezinen
    /// imleç aç/kapa titremesi yapamaz.
    private func keepRect() -> CGRect { padded(screenRect(viewModel.islandBody), dx: 40, bottom: 30) }

    private func padded(_ rect: CGRect, dx: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: rect.minX - dx, y: rect.minY - bottom, width: rect.width + 2 * dx, height: rect.height + bottom + 6)
    }

    func pointerMoved(at time: TimeInterval) {
        let point = pointer()
        // Ada o ekranda gizli olsa da izlenir; yoksa çentikli ekrana dönünce geri gelmezdi.
        if prefs.placement == .pointer, viewModel.presentation.isClosed, let screen,
           !NSMouseInRect(point, screen.frame, false) {
            applyFrame()
        }
        guard panel.isVisible else { return }
        PointerFeed.shared.send(point)
        switch viewModel.presentation {
        case .rest, .compact: pointerNearClosedIsland(point, at: time)
        case .peek: activities.isAlertHeld = screenRect(viewModel.islandBody).contains(point)
        // Sürüklerken mouseMoved gelmez; geldiyse düğme bırakılmıştır.
        case .drop: viewModel.endDrop()
        case .open: pointerNearOpenIsland(point)
        }
    }

    private func pointerNearClosedIsland(_ point: CGPoint, at time: TimeInterval) {
        // Dışarıdayken de beslenir: adaya girildiği andaki hız bilinsin.
        let isPassing = intent.isPassing(at: point, time: time)
        let inside = triggerRect().contains(point), entered = inside && !isInTrigger
        guard inside else {
            guard isInTrigger else { return }
            isInTrigger = false
            isSuppressed = false
            openWork?.cancel()
            wakeWork?.cancel()
            viewModel.setAwake(false)
            return
        }
        isInTrigger = true
        if entered || isPassing { armOpening() }
        wake(after: isPassing ? 0.05 : 0)
    }

    /// Menü çubuğunda gezinen imleç adayı her geçişte uyandırmasın; yavaşlayan ya da ekranın
    /// kenarına dayanıp duran uyandırsın.
    private func wake(after delay: TimeInterval) {
        wakeWork?.cancel()
        guard delay > 0 else { return viewModel.setAwake(true) }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isInTrigger else { return }
            self.viewModel.setAwake(true)
        }
        wakeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Bekleme süresini (yeniden) başlatır. Geçip giden imleç sürekli baştan başlatır ve ada
    /// hiç açılmaz; üst kenara dayanıp duran imleç olay üretmez, son süre dolar ve ada açılır.
    private func armOpening() {
        openWork?.cancel()
        guard prefs.hoverToExpand, !isSuppressed else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isInTrigger, self.viewModel.presentation.isClosed else { return }
            self.viewModel.expand(by: .pointer)
        }
        openWork = work
        let delay = isFullScreen ? max(prefs.hoverDelay, 0.6) : prefs.hoverDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func pointerNearOpenIsland(_ point: CGPoint) {
        if screenRect(viewModel.islandBody).contains(point) { graceRect = nil }
        let inside = keepRect().contains(point) || graceRect?.contains(point) == true
        guard inside != viewModel.isPointerInside else { return }
        viewModel.isPointerInside = inside
        if !inside { viewModel.collapse(afterDelay: prefs.collapseDelay) }
    }

    // MARK: - İzleme dörtgeni

    private func scrolled(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty, !event.phase.isEmpty else { return false }
        // Doğal kaydırma açıkken delta parmağın yönündedir, kapalıyken tersidir.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let direction = swipe.add(
            dx: event.scrollingDeltaX * sign, dy: event.scrollingDeltaY * sign, began: event.phase == .began
        )
        guard let direction else { return true }
        switch (direction, viewModel.isOpen) {
        case (.down, false): viewModel.expand(by: .click)
        case (.up, true): viewModel.collapseNow()
        case (.left, true): step(by: 1)
        case (.right, true): step(by: -1)
        case (.left, false) where viewModel.closed == .live(.music): music.nextTrack()
        case (.right, false) where viewModel.closed == .live(.music): music.previousTrack()
        default: break
        }
        return true
    }

    private func step(by offset: Int) {
        let tabs = prefs.visibleTabs
        guard let index = tabs.firstIndex(of: viewModel.activeTab), tabs.indices.contains(index + offset) else { return }
        // Kamera yalnız açık bir tıklamayla başlar.
        guard tabs[index + offset] != .camera else { return }
        viewModel.select(tabs[index + offset])
    }

    // MARK: - Dosya sürükleme

    /// Dosya çentiğe yaklaşınca ada, imleç daha varmadan bırakma alanını açar.
    func fileDragged(to point: CGPoint?) {
        guard panel.isVisible else { return }
        guard let point else {
            // Bırakma SwiftUI'ye birkaç ms sonra ulaşır; hedef ondan önce yok olmasın.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak viewModel] in viewModel?.endDrop() }
            return
        }
        if viewModel.presentation == .drop {
            if !padded(screenRect(viewModel.islandBody), dx: 24, bottom: 24).contains(point) { viewModel.endDrop() }
        } else if padded(screenRect(viewModel.closedBody), dx: 60, bottom: 44).contains(point) {
            let types = NSPasteboard(name: .drag).types ?? []
            viewModel.beginDrop(hasFiles: types.contains(.fileURL))
        }
    }

    private func checkDropExit() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.viewModel.presentation == .drop else { return }
            if !self.screenRect(self.viewModel.islandBody).contains(self.pointer()) { self.viewModel.endDrop() }
        }
    }

    // MARK: - Pencere

    func applyFrame() {
        screen = ScreenGeometry.target(for: prefs.placement, pointer: pointer())
        guard let screen else { return hidePanel() }
        let wasFullScreen = isFullScreen
        isFullScreen = isShowingFullScreen(screen)
        viewModel.isQuiet = isFullScreen && prefs.fullScreen == .quiet
        // Gizli panel de yerine konur: kısayol onu tam ekranın üstünde açabilir.
        viewModel.refreshGeometry(screen: screen)
        let canvas = viewModel.layout.canvas
        // Fiziksel çentik ekran merkezinden yarım nokta kayık raporlanabilir; çentiğe hizala.
        var frame = screen.topAnchoredRect(width: canvas.width, height: canvas.height)
        frame.origin.x = frame.origin.x.rounded()
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        // Tam ekrandayken kısayolla açılan ada, kullanıcı kapatana dek açık kalır.
        let isOpenOverFullScreen = wasFullScreen && viewModel.isOpen
        if hiddenUntil != nil || !(screen.hasNotch || prefs.showOnNotchlessScreens)
            || isHiddenByFullScreen(on: screen) && !isOpenOverFullScreen {
            hidePanel()
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    /// "Yalnız çentik" çentiksiz ekranda videonun üstünde siyah bir hap bırakırdı; orada
    /// geriye kalacak bir çentik olmadığı için ada bütünüyle çekilir.
    private func isHiddenByFullScreen(on screen: NSScreen) -> Bool {
        guard isFullScreen else { return false }
        return prefs.fullScreen == .hide || prefs.fullScreen == .quiet && !screen.hasNotch
    }

    /// Paneli gizlerken adayı da kapat: `orderOut` SwiftUI hiyerarşisini sökmez, kapanmazsa
    /// kamera görünmeyen pencerede çalışmayı sürdürür.
    private func hidePanel() {
        guard panel.isVisible else { return }
        openWork?.cancel()
        isInTrigger = false
        viewModel.setAwake(false)
        viewModel.collapseNow()
        panel.orderOut(nil)
    }

    var isHidden: Bool { hiddenUntil != nil }

    /// Sunum ya da ekran paylaşımı için geçici gizleme.
    func hide(for duration: TimeInterval) {
        hiddenUntil?.invalidate()
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.unhide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hiddenUntil = timer
        applyFrame()
    }

    func unhide() {
        hiddenUntil?.invalidate()
        hiddenUntil = nil
        applyFrame()
    }
}
