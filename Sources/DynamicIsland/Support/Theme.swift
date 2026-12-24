import SwiftUI

/// Adanın görsel dili. Bütün ada görünümleri yazı boyutunu, tonu ve yüzeyi buradan alır;
/// elle yazılmış opaklık ya da punto kullanılmaz. Ayarlar ve karşılama pencereleri
/// sıradan macOS pencereleridir, sistem stillerini izler.
enum Theme {
    /// Beş kademe. 11 punto, okunacak kelimeler için alt sınırdır; `micro` yalnız rakam taşır.
    enum Text {
        static let title = Font.system(size: 17, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyStrong = Font.system(size: 13, weight: .semibold)
        static let label = Font.system(size: 11, weight: .medium)
        static let micro = Font.system(size: 10, weight: .medium).monospacedDigit()
    }

    /// Opaklık yerine opak griler: iç içe geçince soluklaşmazlar. Yanlarında siyah zemindeki
    /// kontrast oranı yazar; kelimeler için taban 4,5'tir.
    enum Ink {
        static let primary = Color(hex: "#EDEDED")      // 17,9
        static let secondary = Color(hex: "#A6A6A6")    // 8,6
        static let tertiary = Color(hex: "#8A8A8A")     // 6,1
        static let glyph = Color(hex: "#666666")        // 3,7, yalnız simge
    }

    /// Panelin kendisi karttır. Kutu yalnızca basılan, tutulan ya da içine yazılan şeye çizilir.
    enum Surface {
        static let base = Color.black                   // fiziksel çentikle birleşir
        static let well = Color(hex: "#111111")         // logonun zemini: alanlar, bırakma yerleri
        static let raised = Color(hex: "#1F1F1F")       // düğmeler, karolar
        static let pressed = Color(hex: "#2C2C2C")
        static let hairline = Color(hex: "#262626")
    }

    /// Dikkat gerektiren tek renk. Kırmızı markanındır ve hata anlamına gelmez;
    /// yıkıcı eylemler renkle değil, eylemi adlandıran metinle ayrılır.
    static let attention = Color(hex: "#FFB340")

    enum Space {
        static let s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24
    }

    enum Radius {
        static let cover: CGFloat = 12
        static let control: CGFloat = 8
        /// İç köşeler panel köşesiyle eşmerkezli kalır; kullanıcı köşe ayarını değiştirse de.
        static func inner(panel: CGFloat) -> CGFloat { max(panel - Space.l, 8) }
    }
}

extension View {
    /// Basılabilir ya da tutulabilir bir öğenin yüzeyi.
    func raised(_ radius: CGFloat = Theme.Radius.control, highlighted: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(highlighted ? Theme.Surface.pressed : Theme.Surface.raised)
        )
    }

    /// Yazı alanı ya da bırakma yeri.
    func well(_ radius: CGFloat = Theme.Radius.control) -> some View {
        well(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    func well<S: InsettableShape>(in shape: S) -> some View {
        background(shape.fill(Theme.Surface.well)).overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: 1))
    }
}
