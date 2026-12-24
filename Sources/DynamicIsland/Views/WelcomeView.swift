import SwiftUI

/// İlk açılışta tek seferlik karşılama: ada nerede, nasıl açılır, ne saklar. İzin istemez;
/// her izin, onu gerektiren özellik ilk kullanıldığında sorulur.
struct WelcomeView: View {
    @EnvironmentObject private var prefs: Preferences
    let onStart: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Brand.ink
                LogoShape().logoFill(Color.white.opacity(0.035))
                    .frame(width: 420, height: 720).rotationEffect(.degrees(-10)).offset(x: 150, y: 170)
                MascotView(followsPointer: false, assembles: true).frame(width: 82, height: 140)
            }
            .frame(height: 210)
            .clipped()
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Çentiğinizde biri yaşıyor").font(.title2.weight(.bold))
                    Text("Boşken uyur. Müzik başlayınca, süre dolunca ya da toplantı yaklaşınca uyanır.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    step("cursorarrow", "İmleci çentiğe götürün", "Ada açılır. ESC ya da dışarı tıklamak kapatır.")
                    step("tray.and.arrow.down", "Dosyaları çentiğe sürükleyin", "Rafta bekler ya da hemen AirDrop'la gider.")
                    step("keyboard", shortcutTitle, "Kısayollar ve gerisi menü çubuğundaki logoda.")
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { prefs.isTabEnabled(.clipboard) }, set: { prefs.setTab(.clipboard, enabled: $0) }
                    )) {
                        Text("Kopyaladıklarımı sakla")
                        Text("Yalnız bu Mac'te durur, 7 gün sonra silinir. Parola yöneticilerinden gelenler kaydedilmez.").font(.caption).foregroundStyle(.secondary)
                    }
                    LaunchAtLoginToggle()
                }
                Button(action: onStart) { Text("Başla").frame(maxWidth: .infinity) }
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(24)
        }
        .frame(width: 420)
        .ignoresSafeArea()
    }

    private var shortcutTitle: String {
        switch (prefs.islandKey?.label, prefs.clipboardKey?.label) {
        case (let island?, let clipboard?): return "\(island) adayı, \(clipboard) panoyu açar"
        case (let island?, nil): return "\(island) adayı açar"
        default: return "Menü çubuğundan da açılır"
        }
    }

    private func step(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Brand.red).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
