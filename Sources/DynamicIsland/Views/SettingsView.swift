import SwiftUI
import UserNotifications

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, activities, modules, data, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Genel"
        case .appearance: return "Görünüm"
        case .activities: return "Canlı etkinlikler"
        case .modules: return "Modüller"
        case .data: return "Gizlilik ve veriler"
        case .about: return "Hakkında"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .activities: return "waveform"
        case .modules: return "square.grid.2x2"
        case .data: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}

/// Ayarlar penceresi: kenar çubuğu ve sistemin gruplanmış formu. Değişiklikler anında uygulanır.
struct SettingsView: View {
    @ViewState private var section: SettingsSection = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Form {
                switch section {
                case .general: GeneralSettings()
                case .appearance: AppearanceSettings()
                case .activities: ActivitySettings()
                case .modules: ModuleSettings()
                case .data: DataSettings()
                case .about: AboutSettings()
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 700, height: 520)
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                MascotView().frame(width: 20, height: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Dynamic Island").font(.headline)
                    Text("Sürüm \(AppInfo.version)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 40)
            .padding(.bottom, 14)

            ForEach(SettingsSection.allCases) { item in
                Button { section = item } label: {
                    Label { Text(item.title) } icon: { Image(systemName: item.symbol).frame(width: 18) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(section == item ? Color.primary.opacity(0.1) : .clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(width: 190)
        .background(.regularMaterial)
    }
}

// MARK: - Genel

private struct GeneralSettings: View {
    @EnvironmentObject private var prefs: Preferences
    @ObservedObject private var shortcuts = ShortcutCenter.shared

    var body: some View {
        Section {
            LaunchAtLoginToggle()
            Toggle("Dokunsal geri bildirim", isOn: $prefs.hapticsEnabled)
        }
        Section("Açılma") {
            Picker("Adayı aç", selection: $prefs.hoverToExpand) {
                Text("İmleç gelince").tag(true)
                Text("Tıklayınca").tag(false)
            }
            if prefs.hoverToExpand {
                LabeledSlider("Bekleme süresi", value: $prefs.hoverDelay, range: 0...0.6, text: seconds)
            }
            LabeledSlider("İmleç ayrılınca kapanma", value: $prefs.collapseDelay, range: 0.1...1.5, text: seconds)
            Text("Çentiğin üzerinden hızla geçen imleç adayı açmaz. ESC her zaman kapatır; iğne simgesi açık tutar.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Klavye kısayolları") {
            ShortcutRow(title: "Adayı aç", combo: $prefs.islandKey, hasConflict: shortcuts.conflicts.contains(.island))
            ShortcutRow(title: "Panoyu aç", combo: $prefs.clipboardKey, hasConflict: shortcuts.conflicts.contains(.clipboard))
        }
        Section("Ekran") {
            Picker("Adanın yeri", selection: $prefs.placement) {
                ForEach(Preferences.Placement.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Çentiksiz ekranlarda da göster", isOn: $prefs.showOnNotchlessScreens)
            Picker("Tam ekran uygulamalarda", selection: $prefs.fullScreen) {
                ForEach(Preferences.FullScreenBehavior.allCases) { Text($0.title).tag($0) }
            }
        }
    }

    private func seconds(_ value: Double) -> String { String(format: "%.2f sn", locale: Format.locale, value) }
}

/// Tıkla, yeni kısayola bas. ⌫ kaldırır, ESC vazgeçer.
private struct ShortcutRow: View {
    let title: String
    @Binding var combo: KeyCombo?
    let hasConflict: Bool
    @ViewState private var monitor: Any?

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        LabeledContent {
            Button(isRecording ? "Tuşlara basın…" : combo?.label ?? "Kısayol yok") { isRecording ? stop() : start() }
                .monospacedDigit()
        } label: {
            Text(title)
            if hasConflict {
                Text("Başka bir uygulama kullanıyor").foregroundStyle(.orange)
            } else if isRecording {
                Text("⌫ kaldırır, ESC vazgeçer")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 53: stop()
            case 51 where event.modifierFlags.intersection([.command, .option, .control]).isEmpty:
                combo = nil
                stop()
            default:
                guard let pressed = KeyCombo(event: event) else {
                    NSSound.beep()
                    return nil
                }
                combo = pressed
                stop()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Görünüm

private struct AppearanceSettings: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var vm: NotchViewModel

    var body: some View {
        Section {
            Picker("Boşken çentiğin yanında", selection: $prefs.restContent) {
                ForEach(Preferences.RestContent.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Vurgu rengi") { AccentSwatchRow() }
            Text("Karakter, ilerleme çubukları ve süren işler bu renktedir.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Hareket") {
            Picker("Hız", selection: $prefs.animationSpeed) {
                ForEach(Preferences.AnimationSpeed.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Karakter müzikle hareket etsin", isOn: $prefs.showEqualizer)
            Text("Sistem ayarlarındaki Hareketi Azalt açıksa ada kayarak değil, belirerek açılır.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Panel") {
            Picker("Boyut", selection: $prefs.islandSizeMode) {
                ForEach(Preferences.IslandSizeMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if prefs.islandSizeMode == .custom {
                LabeledSlider("Genişlik", value: $prefs.customPanelWidth, range: Preferences.panelWidthRange, text: points)
                LabeledSlider("En fazla yükseklik", value: $prefs.customPanelHeight, range: Preferences.panelHeightRange, text: points)
            }
            LabeledSlider("Köşe yuvarlaklığı", value: $prefs.expandedCornerRadius, range: Preferences.cornerRadiusRange, text: points)
        }
        // Değişikliğin etkisi körlemesine ayarlanmasın: ada birkaç saniye açılır.
        .onChange(of: [prefs.islandSizeMode.size.width, prefs.customPanelWidth, prefs.customPanelHeight, prefs.expandedCornerRadius]) { _ in
            vm.preview(tab: .clipboard, for: 1.8)
        }
    }

    private func points(_ value: Double) -> String { "\(Int(value)) pt" }
}

private struct AccentSwatchRow: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Preferences.accentPalette) { option in
                Button { prefs.accentHex = option.hex } label: {
                    Circle().fill(option.color).frame(width: 18, height: 18)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color.primary, lineWidth: prefs.accentHex == option.hex ? 2 : 0))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(option.name)
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(prefs.accentHex == option.hex ? .isSelected : [])
            }
            ColorPicker("Özel renk", selection: Binding(
                get: { prefs.accentColor }, set: { prefs.accentHex = $0.hexString }
            ), supportsOpacity: false)
            .labelsHidden()
            .help("Özel renk")
        }
    }
}

// MARK: - Canlı etkinlikler

private struct ActivitySettings: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Section {
            Toggle("Müzik", isOn: $prefs.liveMusic)
            Toggle("Şarkı değişince adını göster", isOn: $prefs.announcesTracks).disabled(!prefs.liveMusic)
            Toggle("Zamanlayıcılar", isOn: $prefs.liveTimers)
            Toggle(isOn: $prefs.liveMeetings) {
                Text("Yaklaşan toplantı")
                Text("10 dakika kala belirir, 1 dakika kala katılma kartı çıkar.")
            }
            Toggle("Şarj ve pil azalması", isOn: $prefs.livePower)
        } header: {
            Text("Kapalı adada göster")
        }
        Section("Süre dolunca") {
            Toggle("Ses çal", isOn: $prefs.timerSound)
            Toggle("Sistem bildirimi de gönder", isOn: Binding(get: { prefs.timerNotifications }, set: setNotifications))
        }
        Section("Uyumluluk") {
            Toggle(isOn: $prefs.musicCompatibilityMode) {
                Text("Müziği AppleScript ile oku")
                Text("Çalan parça hiç görünmüyorsa açın. Apple Music ve Spotify için Otomasyon izni ister.")
            }
        }
    }

    /// Bildirim izni yalnız bu anahtar açılırken sorulur.
    private func setNotifications(_ enabled: Bool) {
        guard enabled, Bundle.main.bundleIdentifier != nil else {
            prefs.timerNotifications = false
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            Task { @MainActor in prefs.timerNotifications = granted }
        }
    }
}

// MARK: - Modüller

private struct ModuleSettings: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Section("Sekmeler") {
            ForEach(IslandTab.allCases.filter { $0 != Preferences.lockedTab }) { tab in
                Toggle(isOn: Binding(get: { prefs.isTabEnabled(tab) }, set: { prefs.setTab(tab, enabled: $0) })) {
                    Text(tab.title)
                    Text(detail(tab))
                }
            }
        }
        Section("Zaman sekmesindeki ek kartlar") {
            ForEach(Preferences.ExtraCard.allCases) { card in
                Toggle(card.title, isOn: Binding(get: { prefs.isCardEnabled(card) }, set: { prefs.setCard(card, enabled: $0) }))
            }
        }
    }

    private func detail(_ tab: IslandTab) -> String {
        switch tab {
        case .home: return ""
        case .shelf: return "Çentiğe bırakılan dosyalar"
        case .clipboard: return "Kopyalama geçmişi; kapalıyken hiçbir şey kaydedilmez"
        case .tools: return "Odak, geri sayım, kronometre ve takvim"
        case .notes: return "Hızlı not ve bağlantılar"
        case .camera: return "Yalnız siz açınca çalışan kamera"
        case .browser: return "Çentik içinde küçük bir web sayfası"
        }
    }
}

// MARK: - Gizlilik ve veriler

private struct DataSettings: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var shelf: ShelfManager
    @EnvironmentObject private var clipboard: ClipboardManager
    @ViewState private var pendingLimit: Int?
    @ViewState private var isClearing = false

    var body: some View {
        Section {
            Picker("Saklanacak öğe", selection: Binding(get: { prefs.clipboardLimit }, set: requestLimit)) {
                ForEach(Preferences.clipboardLimitOptions, id: \.self) { Text("\($0)").tag($0) }
            }
            Picker("Şu kadar sonra sil", selection: $prefs.clipboardExpiryDays) {
                ForEach(Preferences.clipboardExpiryOptions, id: \.self) { Text($0 == 0 ? "Hiçbir zaman" : "\($0) gün").tag($0) }
            }
            ForEach(prefs.clipboardExcludedApps.sorted(), id: \.self) { bundle in
                LabeledContent("\(AppNames.name(bundle) ?? bundle) kaydedilmiyor") {
                    Button("Yeniden kaydet") { prefs.clipboardExcludedApps.remove(bundle) }
                }
            }
            LabeledContent("\(clipboard.items.count) öğe saklı") {
                Button("Panoyu temizle…") { isClearing = true }.disabled(clipboard.items.isEmpty)
            }
        } header: {
            Text("Pano geçmişi")
        } footer: {
            Text("Geçmiş yalnız bu Mac'te, şifrelenmemiş bir dosyada durur. Parola yöneticilerinin gizli işaretlediği içerik kaydedilmez. Sabitlenen öğeler sınıra ve süreye takılmaz.")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(
            "\(clipboard.overflow(limit: pendingLimit ?? prefs.clipboardLimit)) eski kayıt silinsin mi?",
            isPresented: Binding(get: { pendingLimit != nil }, set: { if !$0 { pendingLimit = nil } })
        ) {
            Button("Sil ve sınırı düşür", role: .destructive) {
                pendingLimit.map { prefs.clipboardLimit = $0 }
                pendingLimit = nil
            }
        }
        .confirmationDialog("Sabitlenenler dışındaki pano geçmişi silinsin mi?", isPresented: $isClearing) {
            Button("Temizle", role: .destructive) {
                clipboard.clear()
                UndoCenter.shared.settle()
            }
        } message: {
            Text("Bu işlem geri alınamaz.")
        }

        Section {
            Toggle("Dışarı sürüklenen dosya rafta kalsın", isOn: $prefs.shelfKeepsAfterDrag)
            Toggle("Çıkışta rafı boşalt", isOn: $prefs.clearShelfOnQuit)
            LabeledContent("Rafta \(shelf.items.count) öğe var") {
                Button("Rafı boşalt") { shelf.clearNow() }.disabled(shelf.items.isEmpty)
            }
        } header: {
            Text("Raf")
        } footer: {
            Text("Raf dosyalarınızın kendisini gösterir; boşaltmak onları silmez. Rafın kendi oluşturduğu kopyalar Çöp Sepeti'ne taşınır.")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("İzinler") {
            permission("Takvimler", "Zaman sekmesi", .calendars)
            permission("Anımsatıcılar", "Zaman sekmesi", .reminders)
            permission("Kamera", "Ayna", .camera)
        }
    }

    /// Sınır düşünce kayıt silinecekse önce sorulur.
    private func requestLimit(_ limit: Int) {
        if clipboard.overflow(limit: limit) > 0 { pendingLimit = limit } else { prefs.clipboardLimit = limit }
    }

    private func permission(_ title: String, _ use: String, _ pane: SystemSettingsPane) -> some View {
        LabeledContent {
            Button("Ayarı aç") { pane.open() }
        } label: {
            Text(title)
            Text(use)
        }
    }
}

// MARK: - Hakkında

private struct AboutSettings: View {
    private static let repository = "https://github.com/sayweer/dynamicIsland"

    var body: some View {
        Section {
            HStack(spacing: 18) {
                MascotView(mood: .drifting).frame(width: 52, height: 88)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dynamic Island").font(.title2.weight(.bold))
                    Text("Sürüm \(AppInfo.version) · MIT lisansı").foregroundStyle(.secondary)
                    Text("Reklam yok, abonelik yok. Verileriniz Mac'inizden çıkmaz.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        Section {
            link("Kaynak kod", Self.repository)
            link("Sürümler", Self.repository + "/releases")
            link("Hata bildir ya da öneri gönder", Self.repository + "/issues")
        }
    }

    private func link(_ title: String, _ address: String) -> some View {
        LabeledContent(title) { URL(string: address).map { Link("Aç", destination: $0) } }
    }
}

// MARK: - Ortak

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: (Double) -> String

    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: @escaping (Double) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.text = text
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range).labelsHidden().accessibilityLabel(title)
                Text(text(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
            }
            .frame(width: 250)
        }
    }
}
