import ServiceManagement
import SwiftUI

/// "Oturum açıldığında başlat" anahtarı; ayarlarda ve karşılamada aynıdır.
struct LaunchAtLoginToggle: View {
    @ViewState private var isOn = SMAppService.mainApp.status == .enabled
    @ViewState private var failure: String?

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            Text("Oturum açıldığında başlat")
            if let failure { Text(failure) }
        }
    }

    private func set(_ enabled: Bool) {
        do {
            enabled ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister()
            failure = nil
        } catch {
            failure = "Ayarlanamadı: \(error.localizedDescription)"
        }
        isOn = SMAppService.mainApp.status == .enabled
    }
}
