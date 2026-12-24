import AppKit
import Combine
import SwiftUI

/// Uygulama kimliği — sürüm tek kaynaktan (Info.plist) okunur.
enum AppInfo {
    static let version: String = {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }()
}

/// Kullanıcı tercihlerinin tek kaynağı. UserDefaults'a yazar, tüm arayüz buradan okur.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    /// Hiçbir etkinlik yokken çentiğin yanında duran şey.
    enum RestContent: String, CaseIterable, Identifiable {
        case mascot, nothing, clock
        var id: String { rawValue }
        var title: String {
            switch self {
            case .mascot: return "Uyuyan karakter"
            case .nothing: return "Hiçbir şey"
            case .clock: return "Saat ve pil"
            }
        }
    }

    enum FullScreenBehavior: String, CaseIterable, Identifiable {
        case quiet, hide, show
        var id: String { rawValue }
        var title: String {
            switch self {
            case .quiet: return "Yalnız çentik"
            case .hide: return "Gizle"
            case .show: return "Her zamanki gibi"
            }
        }
    }

    enum Placement: String, CaseIterable, Identifiable {
        case notch, main, pointer
        var id: String { rawValue }
        var title: String {
            switch self {
            case .notch: return "Çentikli ekran"
            case .main: return "Ana ekran"
            case .pointer: return "İmlecin olduğu ekran"
            }
        }
    }

    enum IslandSizeMode: String, CaseIterable, Identifiable {
        case compact, normal, large, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .compact: return "Kompakt"
            case .normal: return "Normal"
            case .large: return "Geniş"
            case .custom: return "Özel"
            }
        }
        var size: CGSize {
            switch self {
            case .compact: return CGSize(width: 640, height: 390)
            case .normal: return CGSize(width: 700, height: 430)
            case .large: return CGSize(width: 790, height: 500)
            // .custom'ın gerçek boyutu expandedPanelSize'dan gelir; burası yalnız güvenli geri dönüş.
            case .custom: return Self.normal.size
            }
        }
    }

    enum AnimationSpeed: String, CaseIterable, Identifiable {
        case calm, normal, fast
        var id: String { rawValue }
        var title: String {
            switch self {
            case .calm: return "Sakin"
            case .normal: return "Normal"
            case .fast: return "Hızlı"
            }
        }
        /// Bütün hareket sürelerine uygulanan çarpan.
        var factor: Double {
            switch self {
            case .calm: return 1.35
            case .normal: return 1.0
            case .fast: return 0.7
            }
        }
    }

    /// Zaman sekmesinin altına eklenebilen küçük kartlar.
    enum ExtraCard: String, CaseIterable, Identifiable {
        case water, counter, system
        var id: String { rawValue }
        var title: String {
            switch self {
            case .water: return "Su takibi"
            case .counter: return "Sayaç"
            case .system: return "Sistem monitörü"
            }
        }
        var symbol: String {
            switch self {
            case .water: return "drop.fill"
            case .counter: return "number"
            case .system: return "cpu"
            }
        }
    }

    /// Özel panel boyutu için izin verilen aralıklar. Alt genişlik, sekme adlarının çentiğin
    /// iki yanına sığdığı ölçüdür.
    static let panelWidthRange: ClosedRange<Double> = 640...900
    static let panelHeightRange: ClosedRange<Double> = 340...560
    static let cornerRadiusRange: ClosedRange<Double> = 14...36

    struct AccentOption: Identifiable, Equatable {
        let name: String
        let hex: String
        var id: String { hex }
        var color: Color { Color(hex: hex) }
    }

    /// Logonun kırmızısı.
    static let defaultAccent = "#E30E0E"

    static let accentPalette: [AccentOption] = [
        AccentOption(name: "Kırmızı", hex: defaultAccent),
        AccentOption(name: "Turuncu", hex: "#FF9F0A"),
        AccentOption(name: "Yeşil", hex: "#30D158"),
        AccentOption(name: "Turkuaz", hex: "#64D2FF"),
        AccentOption(name: "Mavi", hex: "#0A84FF"),
        AccentOption(name: "Mor", hex: "#BF5AF2"),
        AccentOption(name: "Pembe", hex: "#FF375F"),
    ]

    static let clipboardLimitOptions = [20, 50, 100]
    /// Gün; 0 süresiz saklar.
    static let clipboardExpiryOptions = [1, 7, 30, 0]

    // MARK: - Saklanan tercihler

    @Published var hoverToExpand: Bool { didSet { save(hoverToExpand, "hoverToExpand") } }
    @Published var hoverDelay: Double { didSet { save(hoverDelay, "hoverDelay") } }
    @Published var collapseDelay: Double { didSet { save(collapseDelay, "collapseDelay") } }
    @Published var hapticsEnabled: Bool { didSet { save(hapticsEnabled, "hapticsEnabled") } }
    @Published var islandKey: KeyCombo? { didSet { save(islandKey, "islandKey") } }
    @Published var clipboardKey: KeyCombo? { didSet { save(clipboardKey, "clipboardKey") } }

    @Published var accentHex: String { didSet { save(accentHex, "accentHex") } }
    @Published var islandSizeMode: IslandSizeMode { didSet { save(islandSizeMode.rawValue, "islandSizeMode") } }
    @Published var customPanelWidth: Double { didSet { save(customPanelWidth, "customPanelWidth") } }
    @Published var customPanelHeight: Double { didSet { save(customPanelHeight, "customPanelHeight") } }
    @Published var expandedCornerRadius: Double { didSet { save(expandedCornerRadius, "expandedCornerRadius") } }
    @Published var animationSpeed: AnimationSpeed { didSet { save(animationSpeed.rawValue, "animationSpeed") } }
    @Published var placement: Placement { didSet { save(placement.rawValue, "placement") } }
    @Published var showOnNotchlessScreens: Bool { didSet { save(showOnNotchlessScreens, "showOnNotchlessScreens") } }
    @Published var fullScreen: FullScreenBehavior { didSet { save(fullScreen.rawValue, "fullScreen") } }

    @Published var restContent: RestContent { didSet { save(restContent.rawValue, "restContent") } }
    @Published var liveMusic: Bool { didSet { save(liveMusic, "liveMusic") } }
    @Published var announcesTracks: Bool { didSet { save(announcesTracks, "announcesTracks") } }
    @Published var liveTimers: Bool { didSet { save(liveTimers, "liveTimers") } }
    @Published var liveMeetings: Bool { didSet { save(liveMeetings, "liveMeetings") } }
    @Published var livePower: Bool { didSet { save(livePower, "livePower") } }
    /// Karakter müzikle birlikte hareket etsin.
    @Published var showEqualizer: Bool { didSet { save(showEqualizer, "showEqualizer") } }

    @Published var timerSound: Bool { didSet { save(timerSound, "timerSound") } }
    /// Bitince sistem bildirimi de gönder; bildirim izni yalnız bu açılırken istenir.
    @Published var timerNotifications: Bool { didSet { save(timerNotifications, "timerNotifications") } }
    /// Müziği sistem köprüsü yerine Apple Events ile oku (Otomasyon izni gerektirir).
    @Published var musicCompatibilityMode: Bool { didSet { save(musicCompatibilityMode, "musicCompatibilityMode") } }

    @Published var clearShelfOnQuit: Bool { didSet { save(clearShelfOnQuit, "clearShelfOnQuit") } }
    /// Dışarı sürüklenen dosya rafta kalsın mı.
    @Published var shelfKeepsAfterDrag: Bool { didSet { save(shelfKeepsAfterDrag, "shelfKeepsAfterDrag") } }
    @Published var clipboardLimit: Int { didSet { save(clipboardLimit, "clipboardLimit") } }
    @Published var clipboardExpiryDays: Int { didSet { save(clipboardExpiryDays, "clipboardExpiryDays") } }
    /// Panosu kaydedilmeyen uygulamaların paket kimlikleri.
    @Published var clipboardExcludedApps: Set<String> {
        didSet { save(clipboardExcludedApps.sorted().joined(separator: ","), "clipboardExcludedApps") }
    }

    @Published var enabledTabs: Set<String> { didSet { save(enabledTabs.sorted().joined(separator: ","), "enabledTabs") } }
    @Published var enabledCards: Set<String> { didSet { save(enabledCards.sorted().joined(separator: ","), "enabledCards") } }

    var accentColor: Color { Color(hex: accentHex) }

    /// Genişlemiş panelin en büyük boyutu; sekmeler bundan kısa olabilir.
    var expandedPanelSize: CGSize {
        guard islandSizeMode == .custom else { return islandSizeMode.size }
        return CGSize(
            width: customPanelWidth.clamped(to: Self.panelWidthRange),
            height: customPanelHeight.clamped(to: Self.panelHeightRange)
        )
    }

    // MARK: - Sekmeler ve kartlar

    /// Kapatılamayan sekme.
    static let lockedTab = IslandTab.home

    func isTabEnabled(_ tab: IslandTab) -> Bool {
        tab == Self.lockedTab || enabledTabs.contains(tab.rawValue)
    }

    func setTab(_ tab: IslandTab, enabled: Bool) {
        guard tab != Self.lockedTab else { return }
        if enabled { enabledTabs.insert(tab.rawValue) } else { enabledTabs.remove(tab.rawValue) }
    }

    /// Ekrandaki sırayla.
    var visibleTabs: [IslandTab] {
        (IslandTab.leading + IslandTab.trailing + IslandTab.utilities).filter(isTabEnabled)
    }

    func isCardEnabled(_ card: ExtraCard) -> Bool { enabledCards.contains(card.rawValue) }

    func setCard(_ card: ExtraCard, enabled: Bool) {
        if enabled { enabledCards.insert(card.rawValue) } else { enabledCards.remove(card.rawValue) }
    }

    /// Kartlar varsayılan olarak kapalıdır; önceki sürümde gerçekten kullanan biri
    /// güncellemeden sonra sayacını kaybolmuş bulmasın.
    func adoptCards(_ cards: [ExtraCard]) {
        guard defaults.object(forKey: "pref.enabledCards") == nil, !cards.isEmpty else { return }
        enabledCards = Set(cards.map(\.rawValue))
    }

    /// Kayıtlı sekme listesini bugünkü sekmelere çevirir. Takvim, Zaman'ın içine taşındı.
    nonisolated static func migrateTabs(_ saved: String?) -> Set<String> {
        guard let saved else {
            return Set(IslandTab.allCases.filter { $0 != .browser }.map(\.rawValue))
        }
        var tabs = Set(saved.split(separator: ",").map(String.init))
        if tabs.contains("calendar") { tabs.insert(IslandTab.tools.rawValue) }
        return tabs.intersection(IslandTab.allCases.map(\.rawValue))
    }

    // MARK: - Yükleme / kaydetme

    private let defaults = UserDefaults.standard
    private var loading = true

    private init() {
        let defaults = self.defaults
        func bool(_ name: String, _ fallback: Bool) -> Bool { defaults.object(forKey: "pref.\(name)") as? Bool ?? fallback }
        func number(_ name: String, _ fallback: Double) -> Double { defaults.object(forKey: "pref.\(name)") as? Double ?? fallback }
        func option<T: RawRepresentable>(_ name: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: "pref.\(name)").flatMap(T.init(rawValue:)) ?? fallback
        }
        func combo(_ name: String, _ fallback: KeyCombo) -> KeyCombo? {
            guard let data = defaults.data(forKey: "pref.\(name)") else { return fallback }
            return try? JSONDecoder().decode(KeyCombo.self, from: data)
        }

        hoverToExpand = bool("hoverToExpand", true)
        hoverDelay = number("hoverDelay", 0.15)
        collapseDelay = number("collapseDelay", 0.4)
        hapticsEnabled = bool("hapticsEnabled", true)
        islandKey = combo("islandKey", .island)
        clipboardKey = combo("clipboardKey", .clipboard)

        accentHex = defaults.string(forKey: "pref.accentHex") ?? Self.defaultAccent
        islandSizeMode = option("islandSizeMode", .normal)
        customPanelWidth = number("customPanelWidth", 700).clamped(to: Self.panelWidthRange)
        customPanelHeight = number("customPanelHeight", 430).clamped(to: Self.panelHeightRange)
        expandedCornerRadius = number("expandedCornerRadius", 24).clamped(to: Self.cornerRadiusRange)
        animationSpeed = option("animationSpeed", .normal)
        placement = option("placement", .notch)
        showOnNotchlessScreens = bool("showOnNotchlessScreens", true)
        fullScreen = option("fullScreen", .quiet)

        restContent = option("restContent", .mascot)
        liveMusic = bool("liveMusic", true)
        announcesTracks = bool("announcesTracks", true)
        liveTimers = bool("liveTimers", true)
        liveMeetings = bool("liveMeetings", true)
        livePower = bool("livePower", true)
        showEqualizer = bool("showEqualizer", true)

        timerSound = bool("timerSound", true)
        timerNotifications = bool("timerNotifications", false)
        musicCompatibilityMode = bool("musicCompatibilityMode", false)

        clearShelfOnQuit = bool("clearShelfOnQuit", defaults.bool(forKey: SettingsKeys.clearShelfOnQuit))
        shelfKeepsAfterDrag = bool("shelfKeepsAfterDrag", false)
        let limit = defaults.object(forKey: "pref.clipboardLimit") as? Int ?? 50
        clipboardLimit = Self.clipboardLimitOptions.contains(limit) ? limit : 50
        // Süre sonu yeni bir davranış: hangi sürümden gelinirse gelinsin var olan geçmiş
        // güncellemeyle silinmesin, yalnız geçmişi olmayan kurulumda açık gelsin.
        if defaults.object(forKey: "pref.clipboardExpiryDays") == nil {
            defaults.set(Persistence.exists("clipboard.json") ? 0 : 7, forKey: "pref.clipboardExpiryDays")
        }
        clipboardExpiryDays = defaults.integer(forKey: "pref.clipboardExpiryDays")
        clipboardExcludedApps = Set((defaults.string(forKey: "pref.clipboardExcludedApps") ?? "").split(separator: ",").map(String.init))

        enabledTabs = Self.migrateTabs(defaults.string(forKey: "pref.enabledTabs"))
        enabledCards = Set((defaults.string(forKey: "pref.enabledCards") ?? "").split(separator: ",").map(String.init))
        loading = false
    }

    private func save(_ value: Any, _ name: String) {
        guard !loading else { return }
        defaults.set(value, forKey: "pref.\(name)")
    }

    /// Boş veri "kapalı" demektir; anahtarın hiç olmaması ise varsayılan kısayol.
    private func save(_ combo: KeyCombo?, _ name: String) {
        save(combo.flatMap { try? JSONEncoder().encode($0) } ?? Data(), name)
    }

    func performHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        guard hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

/// Eski sürümden kalan anahtar; Preferences ilk açılışta bundan taşır.
enum SettingsKeys {
    static let clearShelfOnQuit = "settings.clearShelfOnQuit"
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

extension Color {
    /// "#RRGGBB" biçimindeki hex dizgisinden renk üretir. Geçersiz/eksik hex
    /// sessizce siyaha düşmesin diye varsayılan vurgu rengine geri döner.
    init(hex: String) {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        let valid = cleaned.count == 6 && Scanner(string: cleaned).scanHexInt64(&value)
        let rgb = valid ? value : 0xE30E0E
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            opacity: 1
        )
    }

    /// Rengi "#RRGGBB" biçimine çevirir (ColorPicker seçimini accentHex'e yazmak için).
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        let r = Int((ns.redComponent * 255).rounded())
        let g = Int((ns.greenComponent * 255).rounded())
        let b = Int((ns.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
