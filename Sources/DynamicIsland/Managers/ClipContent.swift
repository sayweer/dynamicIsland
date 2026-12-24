import AppKit

/// Panodan okunanın ne olduğuna karar veren saf mantık.
enum ClipContent {
    enum Choice: Equatable { case files, text, image, nothing }

    /// Bundan uzun metin (bir günlük dosyası, bir veritabanı dökümü) geçmişe alınmaz.
    static let maxTextLength = 500_000

    /// Excel ve Word aynı anda hem metin hem resim koyar; kullanıcı metni ister. Tarayıcının
    /// "Görseli Kopyala"sı ise resmin yanına yalnız adresini koyar; orada resim istenir.
    static func choose(hasFiles: Bool, text: String?, hasImage: Bool) -> Choice {
        if hasFiles { return .files }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, !(hasImage && link(in: trimmed) != nil) { return .text }
        return hasImage ? .image : .nothing
    }

    /// Metnin tamamı tek bir web adresiyse o adres.
    static func link(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count < 4000, !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    /// Arama anahtarı: büyük/küçük harf, aksan ve dört i harfi (i, ı, İ, I) fark etmez.
    static func searchKey(_ text: String) -> String {
        text.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
    }

    /// Bütün kelimeler geçiyorsa eşleşir; sıra önemsizdir.
    static func matches(_ text: String, query: String) -> Bool {
        let haystack = searchKey(text)
        return searchKey(query).split(separator: " ").allSatisfy { haystack.contains($0) }
    }
}
