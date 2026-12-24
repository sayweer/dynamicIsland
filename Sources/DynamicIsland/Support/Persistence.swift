import Foundation
import os

enum Persistence {
    private static let log = Logger(subsystem: "com.opensource.DynamicIsland", category: "Persistence")

    static let appSupportURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DynamicIsland", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            log.error("App Support dizini oluşturulamadı: \(error.localizedDescription, privacy: .public)")
        }
        return dir
    }()

    static func directory(_ name: String) -> URL {
        let dir = appSupportURL.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            log.error("\(name, privacy: .public) dizini oluşturulamadı: \(error.localizedDescription, privacy: .public)")
        }
        return dir
    }

    static func exists(_ fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: appSupportURL.appendingPathComponent(fileName).path)
    }

    /// Bu kayıt daha önce bozulup yana alınmış mı? Öyleyse içindekiler "sahipsiz" sayılmaz.
    static func wasQuarantined(_ fileName: String) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: appSupportURL.path)) ?? []
        return names.contains { $0.hasPrefix(fileName + ".corrupt") }
    }

    /// Açılışta okunamamış dosyalar. Sağlam olabilirler; ilk kayıt üzerlerine yazmaz.
    private static var unreadable: Set<String> = []
    private static let lock = NSLock()

    static func load<T: Decodable>(_ type: T.Type, from fileName: String) -> T? {
        let url = appSupportURL.appendingPathComponent(fileName)
        // İlk açılışta dosya henüz yok — bu normal, sessizce nil dön.
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            // Geçici okuma hatası (başka süreç tutuyor vb.): dosya sağlam olabilir,
            // karantinaya ALMA — aksi halde sağlam veriyi kaybederiz.
            log.error("\(fileName, privacy: .public) okunamadı (geçici): \(error.localizedDescription, privacy: .public)")
            lock.withLock { _ = unreadable.insert(fileName) }
            return nil
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // Decode hatası: veri gerçekten bozuk/uyumsuz. Yana taşıyoruz ki bir sonraki
            // save üzerine yazıp veriyi kalıcı silmesin, kurtarma şansı kalsın.
            log.error("\(fileName, privacy: .public) çözümlenemedi, karantinaya alınıyor: \(error.localizedDescription, privacy: .public)")
            if !quarantine(url) { lock.withLock { _ = unreadable.insert(fileName) } }
            return nil
        }
    }

    static func save<T: Encodable>(_ value: T, to fileName: String) {
        let url = appSupportURL.appendingPathComponent(fileName)
        if lock.withLock({ unreadable.contains(fileName) }) {
            guard quarantine(url) else { return }
            lock.withLock { _ = unreadable.remove(fileName) }
        }
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            log.error("\(fileName, privacy: .public) yazılamadı: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Dosyayı `<isim>.corrupt` olarak yana taşır. Önceki kurtarma kopyasının üzerine
    /// yazılmaz; ikincisi zaman damgası alır.
    private static func quarantine(_ url: URL) -> Bool {
        var backup = url.appendingPathExtension("corrupt")
        if FileManager.default.fileExists(atPath: backup.path) {
            backup = url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        }
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            return true
        } catch {
            log.error("\(url.lastPathComponent, privacy: .public) yana alınamadı: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
