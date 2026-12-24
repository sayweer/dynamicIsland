import AppKit
import Combine

/// Adanın, imleç dışarı çıksa da açık kalması gereken anları bilir: yazı yazılırken,
/// bir menü ya da açılır pencere kullanılırken, sistem diyaloğu beklenirken.
/// Yalnızca kapanmayı erteler; adayı asla açmaz ve ESC ile dışarı tıklamayı engellemez.
@MainActor
final class IslandHold {
    /// Tutma sebebi ortadan kalktığında çağrılır; kapanma yeniden değerlendirilmelidir.
    var onRelease: (() -> Void)?

    private weak var panel: NSPanel?
    private var openMenus = 0
    private weak var openMenu: NSMenu?
    private var held = false
    private var cancellables: Set<AnyCancellable> = []

    init(panel: NSPanel) {
        self.panel = panel
        let center = NotificationCenter.default
        center.publisher(for: NSMenu.didBeginTrackingNotification)
            .sink { [weak self] note in
                self?.openMenus += 1
                self?.openMenu = note.object as? NSMenu
            }
            .store(in: &cancellables)
        center.publisher(for: NSMenu.didEndTrackingNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.openMenus = max(self.openMenus - 1, 0)
                self.reconsider()
            }
            .store(in: &cancellables)
        // Metin boşaldı, odak kalktı ya da panel anahtar olmaktan çıktı.
        Publishers.MergeMany(
            [NSText.didChangeNotification, NSText.didEndEditingNotification, NSWindow.didResignKeyNotification,
             NSWindow.willCloseNotification].map { center.publisher(for: $0) }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.reconsider() }
        .store(in: &cancellables)
    }

    /// Adadan açılmış bir menü varsa onu kapatır. ESC önce menüye aittir.
    func dismissMenu() -> Bool {
        guard openMenus > 0, let openMenu else { return false }
        openMenu.cancelTracking()
        return true
    }

    /// Kapanma anında sorulur; `true` ise ada açık kalır ve sebep kalkınca haber verilir.
    func shouldHold() -> Bool {
        held = isBusy
        return held
    }

    private var isBusy: Bool {
        openMenus > 0
            || NSApp.modalWindow != nil
            || !(panel?.childWindows ?? []).isEmpty
            || (NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible)
            || isTyping
    }

    /// Odak boş bir alandaysa tutmaya değmez; yazılmış metin varsa kullanıcı işini bitirmedi.
    private var isTyping: Bool {
        guard let panel, panel.isKeyWindow, let editor = panel.firstResponder as? NSTextView else { return false }
        return editor.isEditable && !editor.string.isEmpty
    }

    private func reconsider() {
        guard held, !isBusy else { return }
        held = false
        onRelease?()
    }
}
