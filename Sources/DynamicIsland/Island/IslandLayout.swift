import CoreGraphics

/// Adanın o anki hâli. Boyut, tıklama alanı, hover bölgesi ve içerik hep buradan türer.
enum IslandPresentation: Equatable {
    /// Çentik ve yanında uyuyan karakter (ya da seçilen boşta içeriği).
    case rest
    /// Süren bir etkinlik: çentiğin iki yanında kanatlar.
    case compact
    /// Yanıt bekleyen küçük kart: süre doldu, toplantı başlıyor.
    case peek
    /// Üzerine dosya sürükleniyor.
    case drop
    /// Sekmeli panel.
    case open

    var isClosed: Bool { self == .rest || self == .compact }
}

/// Dosya bırakılınca ne olacağı.
enum DropZone: Equatable { case shelf, airDrop }

/// Ekran koordinatından bağımsız, saf boyut hesabı. Çizim, `hitTest` ve hover aynı
/// sonucu okuduğu için birbirinden sapamazlar.
struct IslandLayout: Equatable {
    var notch = CGSize(width: 196, height: 32)
    /// Kullanıcının panel boyutu tercihi; sekmeler bunu aşamaz.
    var maximum = CGSize(width: 700, height: 430)
    var cornerRadius: CGFloat = 24
    /// Zaman sekmesinin altındaki isteğe bağlı kart şeridi (su, sayaç, sistem).
    var hasExtras = false

    /// Çentiğin iki yanındaki içerik genişliği. Sol kanat bilgiyi, sağ kanat karakteri taşır.
    struct Wings: Equatable {
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        static let none = Wings()
        var isEmpty: Bool { leading == 0 && trailing == 0 }
    }

    struct Body: Equatable {
        var width: CGFloat
        var height: CGFloat
        /// Kanatlar eşit değilse ada çentikten bu kadar kayar.
        var offsetX: CGFloat = 0
        var bottomRadius: CGFloat
        /// Ekran kenarıyla birleşen içbükey omuz; gövdenin dışına çizilir.
        var shoulder: CGFloat
    }

    static let peekSize = CGSize(width: 440, height: 66)
    static let dropSize = CGSize(width: 440, height: 136)
    static let mascotWing: CGFloat = 32

    func body(for presentation: IslandPresentation, tab: IslandTab, wings: Wings, awake: Bool = false) -> Body {
        switch presentation {
        case .rest, .compact:
            // İmleç geldiğinde ada hafifçe kabarır: "seni gördüm" demenin en ucuz yolu.
            let swell = awake ? CGSize(width: 10, height: 3) : .zero
            return Body(
                width: notch.width + wings.leading + wings.trailing + swell.width,
                height: notch.height + swell.height,
                offsetX: (wings.trailing - wings.leading) / 2,
                bottomRadius: 10,
                shoulder: wings.isEmpty && !awake ? 0 : 6
            )
        case .peek:
            return Body(
                width: max(Self.peekSize.width, notch.width + 160), height: notch.height + Self.peekSize.height,
                bottomRadius: 22, shoulder: 10
            )
        case .drop:
            return Body(
                width: max(Self.dropSize.width, notch.width + 160), height: notch.height + Self.dropSize.height,
                bottomRadius: cornerRadius, shoulder: 12
            )
        case .open:
            return Body(
                width: maximum.width, height: panelHeight(for: tab),
                bottomRadius: cornerRadius, shoulder: min(cornerRadius * 0.6, 14)
            )
        }
    }

    /// Yükseklik sekmeye aittir: iki satırlık içerik için ekranın beşte biri kapatılmaz.
    /// Veri değişince değil yalnız sekme değişince oynar; panel imlecin altından kaçmasın.
    func panelHeight(for tab: IslandTab) -> CGFloat {
        let content: CGFloat
        switch tab {
        case .home: content = 190
        case .shelf: content = 214
        case .tools: content = hasExtras ? 318 : 266
        case .notes: content = 280
        case .clipboard: content = 346
        case .camera: content = 330
        case .browser: content = .greatestFiniteMagnitude
        }
        return min(notch.height + content + Self.panelInsets, maximum.height)
    }

    /// Sekme satırıyla içerik arasındaki ve içeriğin altındaki boşluk.
    static let panelInsets: CGFloat = 8 + 16

    /// Pencere her zaman bu kadar büyüktür; aç/kapa pencereyi değil içindeki şekli değiştirir.
    var canvas: CGSize {
        CGSize(
            width: max(maximum.width, Self.dropSize.width, notch.width + 2 * Self.widestWing) + 60,
            height: max(maximum.height, notch.height + Self.dropSize.height) + 40
        )
    }

    static let widestWing: CGFloat = 230

    /// Bırakma hâlinde imlecin üzerinde olduğu yarı. Çentik satırı da sayılır; imleç
    /// adaya oradan girer.
    static func dropZone(x: CGFloat, width: CGFloat, targets: [DropZone]) -> DropZone? {
        guard targets.count > 1 else { return targets.first }
        return x > width / 2 ? .airDrop : .shelf
    }
}
