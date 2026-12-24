import AppKit
import Combine
import UniformTypeIdentifiers
import os

struct ShelfItem: Identifiable, Codable, Equatable {
    let id: UUID
    let date: Date
    var fileName: String
    /// Dosyanın yolu. Kopyalarda Application Support içindeki kopya, başvurularda son bilinen yer.
    var storedPath: String
    /// Doluysa öğe kullanıcının kendi dosyasıdır, kopya değil: taşınsa da adı değişse de bulunur.
    var bookmark: Data?
    /// Bırakılan bir bağlantı; dosyası yoktur.
    var link: String?

    var url: URL { link.flatMap(URL.init(string:)) ?? URL(fileURLWithPath: storedPath) }
    var isReference: Bool { bookmark != nil }
    var isLink: Bool { link != nil }
}

/// Geçici dosya rafı: dosyaları çentiğe bırak, gerektiğinde dışarı sürükle ya da AirDrop'la.
///
/// Raf, dosyanın kopyasını değil kendisini gösterir: buradan açıp düzenlenen belge gerçek
/// belgedir. Yalnız kaybolabilecek şeyler kopyalanır (geçici klasörler, bırakılan görsel ve
/// metin) ve o kopyalar silinmez, Çöp Sepeti'ne gider; başka nüshası olmayabilir.
@MainActor
final class ShelfManager: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    /// Bu oturumda en son eklenenler; görünüm bir an vurgular.
    @Published private(set) var fresh: Set<UUID> = []
    /// Eklenemeyen dosyanın nedeni; sessizce kaybolmasın.
    @Published private(set) var failure: String?

    private let shelfDir = Persistence.directory("Shelf")
    private let log = Logger(subsystem: "com.opensource.DynamicIsland", category: "Shelf")
    private var failureEnd: DispatchWorkItem?

    init() {
        guard let saved = Persistence.load([ShelfItem].self, from: "shelf.json") else { return }
        // Kendi kopyası kaybolmuş kayıtlar düşer; başvurular diski bağlı olmayabilir, kalır.
        items = saved.filter { $0.isReference || $0.isLink || FileManager.default.fileExists(atPath: $0.storedPath) }
        if !Persistence.wasQuarantined("shelf.json") { sweepOrphans(known: saved) }
    }

    /// Raftan çıkmış ama diskte bekletilmiş kopyaları Çöp Sepeti'ne taşır. Yalnız kayıt
    /// dosyası sağlam okunduysa çağrılır; yoksa rafın tamamı sahipsiz görünürdü.
    private func sweepOrphans(known: [ShelfItem]) {
        let kept = Set(known.map { $0.url.deletingLastPathComponent().lastPathComponent })
        let folders = (try? FileManager.default.contentsOfDirectory(at: shelfDir, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil && !kept.contains(folder.lastPathComponent) {
            empty(folder)
        }
    }

    private func empty(_ folder: URL) {
        do {
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            }
            try FileManager.default.removeItem(at: folder)
        } catch {
            log.error("Raf kopyası Çöp Sepeti'ne taşınamadı: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Ekleme

    /// Asıl dosya kaybolabilir mi? Ekran görüntüsü küçük resmi ve tarayıcıdan sürüklenen
    /// görseller geçici klasörden gelir ve birkaç saniye sonra silinir.
    nonisolated static func isTransient(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        return path.hasPrefix(temporary)
            || path.hasPrefix("/private/var/folders/") || path.hasPrefix("/private/tmp/")
            || path.contains("/TemporaryItems/") || path.contains("/com.apple.") && path.contains("/Caches/")
    }

    @discardableResult
    func add(fileURL: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            report("“\(fileURL.lastPathComponent)” bulunamadı")
            return false
        }
        if !Self.isTransient(fileURL) {
            if let index = items.firstIndex(where: { $0.isReference && $0.storedPath == fileURL.path }) {
                insert(items.remove(at: index))
                return true
            }
            if let bookmark = try? fileURL.bookmarkData() {
                insert(ShelfItem(
                    id: UUID(), date: Date(), fileName: fileURL.lastPathComponent, storedPath: fileURL.path, bookmark: bookmark
                ))
                return true
            }
        }
        return addCopy(named: fileURL.lastPathComponent) { try FileManager.default.copyItem(at: fileURL, to: $0) }
    }

    /// Sürüklemeden ekleme: klavye ve VoiceOver ile rafa dosya koymanın yolu.
    func addViaOpenPanel() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Rafa Ekle"
        panel.prompt = "Ekle"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return false }
        for url in panel.urls.reversed() { add(fileURL: url) }
        return true
    }

    func copy(_ item: ShelfItem) {
        guard let url = resolve(item) else { return report("“\(item.fileName)” bulunamadı") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
    }

    func add(imageData: Data, name: String?, type: UTType) {
        let base = name.flatMap { $0.isEmpty ? nil : ($0 as NSString).deletingPathExtension } ?? "Görsel \(Self.stamp())"
        addCopy(named: "\(base).\(type.preferredFilenameExtension ?? "png")") { try imageData.write(to: $0) }
    }

    func add(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = ClipContent.link(in: trimmed) {
            add(link: url)
            return
        }
        // İlk satır, altı tane "Not-141233.txt"den daha çok şey anlatır.
        let title = trimmed.components(separatedBy: .newlines).first?.prefix(40)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") ?? "Not"
        addCopy(named: "\(title).txt") { try text.write(to: $0, atomically: true, encoding: .utf8) }
    }

    func add(link url: URL) {
        items.removeAll { $0.link == url.absoluteString }
        insert(ShelfItem(
            id: UUID(), date: Date(), fileName: url.host.map { $0 + url.path } ?? url.absoluteString,
            storedPath: "", link: url.absoluteString
        ))
    }

    @discardableResult
    private func addCopy(named name: String, write: (URL) throws -> Void) -> Bool {
        let id = UUID()
        let folder = shelfDir.appendingPathComponent(id.uuidString, isDirectory: true)
        let target = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try write(target)
        } catch {
            log.error("Rafa eklenemedi: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: folder)
            report("“\(name)” rafa eklenemedi")
            return false
        }
        insert(ShelfItem(id: id, date: Date(), fileName: name, storedPath: target.path))
        return true
    }

    private func insert(_ item: ShelfItem) {
        items.insert(item, at: 0)
        persist()
        fresh.insert(item.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.fresh.remove(item.id) }
    }

    private func report(_ message: String) {
        failureEnd?.cancel()
        failure = message
        let work = DispatchWorkItem { [weak self] in self?.failure = nil }
        failureEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// SwiftUI `onDrop` sağlayıcıları. Hepsi okunduktan sonra kaç öğe eklendiğini bildirir.
    func handle(providers: [NSItemProvider], completion: @escaping (Int) -> Void = { _ in }) -> Bool {
        let before = Set(items.map(\.id))
        let group = DispatchGroup()
        var handled = false
        // Bırakılan sıra korunur: sonuncu eklenen en öne geçtiği için tersten yürünür.
        for provider in providers.reversed() {
            guard let kind = DropUtilities.kind(of: provider) else { continue }
            handled = true
            group.enter()
            let name = provider.suggestedName
            DropUtilities.load(kind, from: provider) { [weak self] payload in
                Task { @MainActor in
                    defer { group.leave() }
                    guard let self else { return }
                    switch payload {
                    case .file(let url): self.add(fileURL: url)
                    case .image(let data, let type): self.add(imageData: data, name: name, type: type)
                    case .link(let url): self.add(link: url)
                    case .text(let text): self.add(text: text)
                    case nil: self.report("Bırakılan öğe okunamadı")
                    }
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            completion(self.items.filter { !before.contains($0.id) }.count)
        }
        return handled
    }

    // MARK: - Çözümleme

    /// Öğenin bugünkü yeri. Asıl dosya taşındıysa kaydı günceller; bulunamıyorsa nil.
    /// Yalnız raf ekrandayken ve öğe kullanılırken çağrılır: arka planda çağrılsa macOS
    /// Masaüstü ya da İndirilenler izni sorardı.
    func resolve(_ item: ShelfItem) -> URL? {
        if item.isLink { return item.url }
        if let bookmark = item.bookmark {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            if url.path != item.storedPath, let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index].storedPath = url.path
                items[index].fileName = url.lastPathComponent
                if stale { items[index].bookmark = try? url.bookmarkData() }
                persist()
            }
            return url
        }
        return FileManager.default.fileExists(atPath: item.storedPath) ? item.url : nil
    }

    // MARK: - Eylemler

    func open(_ item: ShelfItem) {
        guard let url = resolve(item) else { return report("“\(item.fileName)” bulunamadı") }
        NSWorkspace.shared.open(url)
    }

    func airDrop(_ selection: [ShelfItem]) {
        airDrop(urls: selection.compactMap(resolve))
    }

    func airDrop(urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        guard service.canPerform(withItems: urls) else { return report("Bu öğe AirDrop'la gönderilemiyor") }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    func revealInFinder(_ item: ShelfItem) {
        guard let url = resolve(item) else { return report("“\(item.fileName)” bulunamadı") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Raftan çıkarır; `UndoCenter` süresi dolana dek geri alınabilir. Dışarı sürüklenen
    /// kopyayı alan uygulama hâlâ yolundan okuyor olabilir (Terminal, video düzenleyici);
    /// o kopyalar `keepsFiles` ile bir sonraki açılışa dek yerinde kalır.
    func remove(_ removed: [ShelfItem], keepsFiles: Bool = false) {
        let ids = Set(removed.map(\.id)), previous = items
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        persist()
        UndoCenter.shared.offer(
            removed.count == 1 ? "“\(removed[0].fileName)” raftan çıkarıldı" : "\(removed.count) öğe raftan çıkarıldı",
            undo: { [weak self] in
                guard let self else { return }
                // Arada eklenenler korunur.
                let added = self.items.filter { item in !previous.contains { $0.id == item.id } }
                self.items = added + previous
                self.persist()
            },
            commit: { [weak self] in if !keepsFiles { self?.discard(removed) } }
        )
    }

    /// Çıkışta raf temizleme tercihi: geri alma beklenmez.
    func clearNow() {
        let all = items
        items = []
        persist()
        discard(all)
    }

    /// Yalnız kendi kopyalarımız ortadan kalkar, onlar da Çöp Sepeti'ne gider.
    private func discard(_ removed: [ShelfItem]) {
        for item in removed where !item.isReference && !item.isLink {
            let folder = item.url.deletingLastPathComponent()
            guard folder.deletingLastPathComponent().standardizedFileURL == shelfDir.standardizedFileURL else { continue }
            empty(folder)
        }
    }

    private static func stamp() -> String {
        Format.time(Date()).replacingOccurrences(of: ":", with: ".")
    }

    private func persist() { Persistence.save(items, to: "shelf.json") }
}
