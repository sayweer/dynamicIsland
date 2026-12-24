import Foundation
import UniformTypeIdentifiers

/// Sürüklenen öğeyi, kaynağın sunduğu en özgün hâliyle okur.
enum DropUtilities {
    enum Kind { case file, image(UTType), link, text }

    enum Payload {
        case file(URL)
        case image(Data, UTType)
        case link(URL)
        case text(String)
    }

    /// Dosya her zaman kazanır. Tarayıcıdan gelen görsel hem bağlantı hem veri taşır; veri
    /// tercih edilir. Yalnız metin taşıyan bir seçim bağlantı sayılmaz.
    static func kind(of provider: NSItemProvider) -> Kind? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { return .file }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        // Özgün biçim (JPEG, WebP, GIF) TIFF'e yeğlenir: boyut ve kalite korunur.
        if let image = types.first(where: { $0.conforms(to: .image) && $0 != .tiff && $0 != .image })
            ?? types.first(where: { $0.conforms(to: .image) }) {
            return .image(image)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) { return .link }
        return provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) ? .text : nil
    }

    static func load(_ kind: Kind, from provider: NSItemProvider, completion: @escaping (Payload?) -> Void) {
        switch kind {
        case .file:
            loadURL(from: provider, type: .fileURL) { completion($0.map(Payload.file)) }
        case .image(let type):
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                completion(data.map { Payload.image($0, type) })
            }
        case .link:
            loadURL(from: provider, type: .url) { completion($0.map(Payload.link)) }
        case .text:
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let text = item as? String ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                completion(text.flatMap { $0.isEmpty ? nil : Payload.text($0) })
            }
        }
    }

    /// Dosya adreslerini bırakıldıkları sırayla, ana kuyrukta teslim eder.
    static func loadFileURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var found: [Int: URL] = [:]
        for (index, provider) in providers.enumerated()
        where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            loadURL(from: provider, type: .fileURL) { url in
                lock.withLock { found[index] = url }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(found.keys.sorted().compactMap { found[$0] }) }
    }

    /// Kaynak uygulamaya göre öğe `Data` ya da `NSURL` gelebilir.
    private static func loadURL(from provider: NSItemProvider, type: UTType, completion: @escaping (URL?) -> Void) {
        provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
            completion(url(from: item))
        }
    }

    /// Finder dosyayı yoluyla değil kimliğiyle (`file:///.file/id=…`) verebilir; macOS 27'de
    /// sonuna boş bayt da eklenebiliyor ve öyle çözülemiyor.
    static func url(from item: Any?) -> URL? {
        var found = item as? URL
        if found == nil, var data = item as? Data {
            while let last = data.last, [0, 0x0A, 0x20].contains(last) { data.removeLast() }
            found = data.isEmpty ? nil : URL(dataRepresentation: data, relativeTo: nil)
        }
        guard let found, found.isFileURL else { return found }
        return (found as NSURL).filePathURL ?? found
    }
}
