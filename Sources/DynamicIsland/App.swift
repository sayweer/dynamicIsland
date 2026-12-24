import AppKit

@main
struct DynamicIslandApp {
    @MainActor static var delegate: AppDelegate?
    /// App Nap koruması yalnızca bu token yaşadığı sürece etkin kalır —
    /// saklanmazsa aktivite anında sona erer.
    @MainActor static var appNapToken: NSObjectProtocol?

    @MainActor
    static func main() {
        ProcessInfo.processInfo.disableAutomaticTermination("Her zaman aktif menü çubuğu yardımcı uygulaması")
        // Arka plandaki widget timer'ları (saat, pil, ağ hızı, müzik) başka
        // uygulama önplandayken de zamanında çalışsın diye App Nap'i bastırır.
        // (Hover algılama zaten event-driven global monitörle çalışıyor, Nap'ten
        // etkilenmez.) .latencyCritical bilinçli KULLANILMIYOR — Apple "çok az
        // uygulamanın ihtiyacı olur" der, sürekli açık kalması pil maliyeti yaratır.
        appNapToken = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Menü çubuğu widget'larının güncel kalması"
        )

        let app = NSApplication.shared
        endOlderCopies()
        let appDelegate = AppDelegate()
        delegate = appDelegate
        app.delegate = appDelegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    /// Güncellemeden sonra eski sürüm hâlâ çalışıyor olabilir. İki ada üst üste binmesin ve
    /// iki kopya aynı kayıt dosyalarına yazmasın diye yeni açılan devralır. Kayıtlar
    /// okunmadan önce çağrılır: eski kopya kapanırken son hâlini yazar.
    @MainActor
    private static func endOlderCopies() {
        guard let identifier = Bundle.main.bundleIdentifier else { return }
        let current = NSRunningApplication.current
        let started = (current.launchDate ?? Date(), current.processIdentifier)
        let older = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            $0.processIdentifier != started.1 && ($0.launchDate ?? .distantPast, $0.processIdentifier) < started
        }
        for app in older {
            app.terminate()
            let deadline = Date().addingTimeInterval(3)
            while kill(app.processIdentifier, 0) == 0, Date() < deadline { usleep(50_000) }
            if kill(app.processIdentifier, 0) == 0 { app.forceTerminate() }
        }
    }
}
