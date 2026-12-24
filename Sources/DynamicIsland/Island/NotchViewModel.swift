import AppKit
import Combine
import SwiftUI

enum IslandTab: String, CaseIterable, Identifiable {
    // Ham değerler kayıtlı tercihlerde yaşar; değiştirme.
    case home, shelf, clipboard, tools, notes, camera, browser

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .home: return "music.note.house.fill"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .tools: return "timer"
        case .notes: return "note.text"
        case .camera: return "web.camera.fill"
        case .browser: return "safari.fill"
        }
    }

    var title: String {
        switch self {
        case .home: return "Şimdi"
        case .shelf: return "Raf"
        case .clipboard: return "Pano"
        case .tools: return "Zaman"
        case .notes: return "Notlar"
        case .camera: return "Ayna"
        case .browser: return "Tarayıcı"
        }
    }

    /// Çentiğin solunda ve sağında adıyla duran sekmeler.
    static let leading: [IslandTab] = [.home, .shelf, .clipboard]
    static let trailing: [IslandTab] = [.tools, .notes]
    /// Sağ uçta simgeyle duran yardımcılar.
    static let utilities: [IslandTab] = [.camera, .browser]
}

/// Adanın durum makinesi. Hâl tek yerden türetilir: açık mı, üzerine dosya mı geliyor,
/// yanıt bekleyen kart mı var, süren bir etkinlik mi var.
@MainActor
final class NotchViewModel: ObservableObject {
    enum OpenReason { case pointer, click, keyboard, preview }

    @Published private(set) var presentation: IslandPresentation = .rest
    @Published private(set) var activeTab: IslandTab = .home
    @Published private(set) var closed: ClosedContent = .rest(.mascot)
    @Published private(set) var alert: IslandAlert?
    @Published private(set) var wings = IslandLayout.Wings.none
    @Published private(set) var layout = IslandLayout()
    /// İmleç kapalı adanın üzerinde: karakter uyanır, ada hafifçe kabarır.
    @Published private(set) var isAwake = false
    @Published private(set) var isPinned = false
    @Published private(set) var dropZone: DropZone?
    /// Sürüklenen şey AirDrop'la gönderilebilir mi (dosya mı, yoksa metin/bağlantı mı).
    @Published private(set) var dropTargets: [DropZone] = [.shelf, .airDrop]

    /// Sekme görünümü açılır açılmaz imleci yazı alanına koysun mu.
    private(set) var openReason: OpenReason = .pointer
    /// İmleç adanın içindeyken gecikmeli kapanma işlemez. Görünüm okumadığı için yayınlanmaz.
    var isPointerInside = false
    /// Tam ekranda kanatlar ve haberler gizlenir; yalnız çentik kalır.
    var isQuiet = false { didSet { if isQuiet != oldValue { resolve() } } }

    /// Kapanma anında sorulur: yazı yazılıyor ya da menü açıksa ada beklesin.
    var shouldHoldOpen: (() -> Bool)?
    /// Sürükleme adadan çıkmış görünüyor; pencere denetçisi konuma bakıp doğrular.
    var onDropExit: (() -> Void)?
    /// Ada zaten açıkken kısayolla çağrıldı; yazılanlar öndeki uygulamaya gitmesin.
    var onKeyboardNeeded: (() -> Void)?
    /// Adadan dışarı sürükleme sürüyor; ada kendi içeriğini yeniden rafa almasın.
    var isDraggingOut = false
    /// Ekrandaki bir nokta adanın üzerinde mi.
    var contains: (CGPoint) -> Bool = { _ in true }

    var isOpen: Bool { presentation == .open }

    var islandBody: IslandLayout.Body {
        layout.body(for: presentation, tab: activeTab, wings: wings, awake: isAwake)
    }

    /// Panel açıkken bile kapalı adanın kapladığı yer.
    var closedBody: IslandLayout.Body {
        layout.body(for: .compact, tab: activeTab, wings: wings)
    }

    private var open = false
    private var dropping = false
    private var closeWork: DispatchWorkItem?
    private var lastClosed = Date.distantPast
    private let prefs = Preferences.shared

    // MARK: - Hâlin türetilmesi

    private func resolve() {
        let nextWings = isQuiet ? .none : Self.wings(for: closed)
        let next: IslandPresentation
        if open {
            next = .open
        } else if dropping {
            next = .drop
        } else if alert != nil {
            next = .peek
        } else if case .rest = closed {
            next = .rest
        } else {
            next = isQuiet ? .rest : .compact
        }
        guard next != presentation || nextWings != wings else { return }
        withAnimation(Motion.standard) {
            if !next.isClosed { isAwake = false }
            presentation = next
            wings = nextWings
        }
    }

    func show(closed newClosed: ClosedContent, alert newAlert: IslandAlert?) {
        if newClosed != closed || newAlert != alert {
            withAnimation(Motion.standard) {
                closed = newClosed
                alert = newAlert
            }
        }
        // İçerik aynı olsa da çağrılır: açılışta kanatlar henüz hesaplanmamıştır.
        resolve()
    }

    /// Kanat genişlikleri içerikten gelir; menü çubuğundan gereğinden fazla yer alınmaz.
    static func wings(for content: ClosedContent) -> IslandLayout.Wings {
        let creature = IslandLayout.mascotWing
        switch content {
        case .rest(.mascot): return .init(leading: 0, trailing: creature)
        case .rest(.nothing): return .none
        case .rest(.clock): return .init(leading: 56, trailing: 56)
        case .live(.music): return .init(leading: 38, trailing: creature)
        case .live(.timer(let mode)): return .init(leading: mode == .stopwatch ? 82 : 74, trailing: creature)
        case .live(.meeting): return .init(leading: 78, trailing: creature)
        case .announcement(.track(let title, let artist)):
            let text = artist.isEmpty ? title : "\(title)  \(artist)"
            let width = TextMeasure.width(text, size: 12, weight: .medium)
            return .init(leading: min(38 + 8 + width + 4, IslandLayout.widestWing), trailing: creature)
        case .announcement(.power): return .init(leading: 74, trailing: creature)
        case .announcement(.shelved): return .init(leading: 58, trailing: creature)
        }
    }

    // MARK: - Geometri

    func refreshGeometry(screen: NSScreen) {
        var next = layout
        next.notch = screen.islandSize
        next.maximum = prefs.expandedPanelSize
        next.cornerRadius = prefs.expandedCornerRadius
        next.hasExtras = !prefs.enabledCards.isEmpty
        // Aynı değeri yayınlamak gereksiz yeniden çizim demektir.
        if next != layout { layout = next }
    }

    // MARK: - Aç / kapat

    func expand(tab: IslandTab? = nil, by reason: OpenReason = .pointer) {
        closeWork?.cancel()
        let target = tab ?? (open ? activeTab : preferredTab())
        let resolved = prefs.isTabEnabled(target) ? target : .home
        openReason = reason
        if open {
            if reason == .keyboard { onKeyboardNeeded?() }
            select(resolved)
            return
        }
        open = true
        dropping = false
        activeTab = resolved
        prefs.performHaptic()
        resolve()
    }

    /// Adaya gelen kişi neye bakmak istiyor? Önce kanatta süren işe, sonra az önce bıraktığı
    /// yere, yoksa Şimdi'ye. Ayna hiçbir zaman kendiliğinden açılmaz: kamera ışığı yalnız
    /// açık bir tıklamayla yanar.
    private func preferredTab(now: Date = Date()) -> IslandTab {
        switch closed {
        case .live(.timer), .live(.meeting): return .tools
        case .announcement(.shelved): return .shelf
        default: break
        }
        let recentlyUsed = now.timeIntervalSince(lastClosed) < 30
        return recentlyUsed && activeTab != .camera ? activeTab : .home
    }

    func select(_ tab: IslandTab) {
        guard tab != activeTab else { return }
        prefs.performHaptic(.generic)
        withAnimation(Motion.standard) { activeTab = tab }
    }

    /// İmleç ayrıldı: kısa bir süre bekle, hâlâ gerek yoksa kapan.
    func collapse(afterDelay delay: TimeInterval) {
        closeWork?.cancel()
        guard open else { return }
        // Önizlemeye girip çıkan kişi onu kullanmıştır; kendi kapanışı iptal edildiği için
        // artık sıradan bir açık ada gibi kapanmalıdır.
        if openReason == .preview { openReason = .pointer }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isPointerInside, !self.isPinned,
                  self.openReason == .pointer || self.openReason == .click,
                  self.shouldHoldOpen?() != true else { return }
            self.collapseNow()
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// ESC, dışarı tıklama ya da bir şey başlatıldığında: beklemeden kapan.
    func collapseNow() {
        closeWork?.cancel()
        guard open else { return }
        open = false
        isPinned = false
        lastClosed = Date()
        resolve()
    }

    /// Ayarlarda boyut değişirken ya da karşılamadan sonra adayı kısa süre gösterir.
    func preview(tab: IslandTab, for duration: TimeInterval) {
        guard !open || openReason == .preview else { return }
        if !open || activeTab != tab { expand(tab: tab, by: .preview) }
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.openReason == .preview else { return }
            // İmleç içerideyse artık önizleme değil, kullanımdır.
            if self.isPointerInside { self.openReason = .pointer } else { self.collapseNow() }
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func togglePin() {
        isPinned.toggle()
        prefs.performHaptic(.generic)
        if !isPinned, !isPointerInside { collapse(afterDelay: 0.4) }
    }

    func setAwake(_ awake: Bool) {
        guard awake != isAwake, presentation.isClosed || !awake else { return }
        withAnimation(Motion.wake) { isAwake = awake }
    }

    // MARK: - Dosya sürükleme

    /// Sürüklenen içeriği alabilecek hedefler. Raf kapalıysa hiçbir şey gizlice rafa girmez;
    /// AirDrop yalnız gerçek dosya kabul eder. Boşsa ada sürüklemeyi görmezden gelir.
    func targets(hasFiles: Bool) -> [DropZone] {
        (prefs.isTabEnabled(.shelf) ? [.shelf] : []) + (hasFiles ? [.airDrop] : [])
    }

    func beginDrop(hasFiles: Bool) {
        let targets = targets(hasFiles: hasFiles)
        guard !targets.isEmpty else { return }
        closeWork?.cancel()
        if dropTargets != targets { dropTargets = targets }
        guard !dropping else { return }
        // Açık panel de bırakma hâline geçer; hedefler her zaman aynı yerde olsun.
        open = false
        isPinned = false
        dropping = true
        prefs.performHaptic()
        resolve()
    }

    func aim(_ zone: DropZone?) {
        guard zone != dropZone else { return }
        if zone != nil { prefs.performHaptic(.generic) }
        withAnimation(Motion.quick) { dropZone = zone }
    }

    func endDrop() {
        guard dropping else { return }
        dropping = false
        dropZone = nil
        resolve()
    }
}

/// Kanat genişliğini çizimden önce bilmek için metin ölçümü.
enum TextMeasure {
    static func width(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }
}
