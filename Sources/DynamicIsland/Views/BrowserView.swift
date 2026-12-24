import SwiftUI

/// Pencere değiştirmeden hızlı arama: çentik içinde mini tarayıcı.
struct BrowserView: View {
    @EnvironmentObject private var browser: BrowserModel
    @EnvironmentObject private var vm: NotchViewModel
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                IconButton(symbol: "chevron.left", label: "Geri") { browser.goBack() }
                    .disabled(!browser.canGoBack).opacity(browser.canGoBack ? 1 : 0.35)
                IconButton(symbol: "chevron.right", label: "İleri") { browser.goForward() }
                    .disabled(!browser.canGoForward).opacity(browser.canGoForward ? 1 : 0.35)
                HStack(spacing: 6) {
                    if browser.isLoading { ProgressView().controlSize(.mini) } else {
                        Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Ink.tertiary)
                    }
                    TextField(
                        "Adres", text: $browser.addressText,
                        prompt: Text("Ara ya da adres yaz").foregroundColor(Theme.Ink.tertiary)
                    )
                    .textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
                    .focused($addressFocused)
                    .onSubmit { browser.submit() }
                    // Odaktayken URL değişimleri yazılan metni ezmesin.
                    .onChange(of: addressFocused) { browser.isEditingAddress = $0 }
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .well(in: Capsule(style: .circular))
                IconButton(symbol: "arrow.clockwise", label: "Yenile") { browser.reload() }
                IconButton(symbol: "safari", label: "Varsayılan tarayıcıda aç", size: 13) {
                    browser.openInDefaultBrowser()
                    vm.collapseNow()
                }
            }
            if browser.loadFailed {
                EmptyState(
                    mood: .sleepy, title: "Sayfa yüklenemedi", detail: "Bağlantınızı kontrol edip yeniden deneyin.",
                    actionTitle: "Yeniden dene"
                ) { browser.retry() }
            } else if browser.hasPage {
                WebViewRepresentable(webView: browser.webView)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                EmptyState(title: "Hızlı arama", detail: "Pencere değiştirmeden bakın; sayfa ada kapanınca da durur.")
                    .background { Watermark() }
            }
        }
        .onAppear { if vm.openReason == .keyboard { addressFocused = true } }
    }
}
