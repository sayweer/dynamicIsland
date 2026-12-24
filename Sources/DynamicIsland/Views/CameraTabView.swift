import SwiftUI

/// Ayna: toplantıdan önce hızlı bir bakış. Kamera yalnız bu sekme görünürken çalışır.
struct CameraTabView: View {
    @EnvironmentObject private var camera: CameraManager
    /// Loş odada yüzü aydınlatan beyaz çerçeve.
    @ViewState private var isLit = false

    var body: some View {
        Group {
            if camera.authorized == false {
                EmptyState(
                    mood: .sleepy, title: "Kamera erişimi kapalı", detail: "Gizlilik ve Güvenlik ayarlarından açabilirsiniz.",
                    actionTitle: "Sistem Ayarları'nı aç"
                ) { SystemSettingsPane.camera.open() }
            } else if camera.unavailable {
                EmptyState(
                    mood: .sleepy, title: "Kamera bulunamadı", detail: "Bağlı bir kamera algılanamadı.", actionTitle: "Yeniden dene"
                ) { camera.start() }
            } else if camera.timedOut {
                EmptyState(
                    mood: .sleepy, title: "Ayna kapandı", detail: "Kamera ışığı boşuna yanmasın diye 3 dakika sonra kapanır.",
                    actionTitle: "Yeniden aç"
                ) { camera.start() }
            } else {
                mirror
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    private var mirror: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return CameraPreview(session: camera.session)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(shape)
            .overlay { if !camera.isRunning { ProgressView().controlSize(.small) } }
            .padding(isLit ? 18 : 0)
            .background(shape.fill(.white).opacity(isLit ? 1 : 0))
            .overlay(alignment: .bottomTrailing) {
                IconButton(symbol: isLit ? "sun.max.fill" : "sun.max", label: "Işık", size: 13, target: 32, ink: Theme.Ink.primary, isOn: true) {
                    withAnimation(Motion.standard) { isLit.toggle() }
                }
                .padding(isLit ? 24 : 8)
            }
            .frame(maxWidth: .infinity)
    }
}
