import SwiftUI

/// Açık ada: çentik satırında adıyla duran sekmeler, altında seçili sekmenin içeriği.
struct PanelView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        VStack(spacing: 0) {
            // Boş ekranların filigranı sekme adlarının üstüne binmesin.
            PanelHeader().frame(height: vm.layout.notch.height).zIndex(1)
            content
                .padding(.top, 8)
                .padding([.horizontal, .bottom], Theme.Space.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .id(vm.activeTab)
                .transition(vm.activeTab == .camera || vm.activeTab == .browser ? .plainFade : .handoff)
        }
        .overlay(alignment: .bottom) { UndoBar() }
        .overlay {
            IslandEdge(shoulder: vm.islandBody.shoulder, bottom: vm.islandBody.bottomRadius)
                .stroke(Theme.Surface.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onChange(of: prefs.enabledTabs) { _ in
            if !prefs.isTabEnabled(vm.activeTab) { vm.select(.home) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch vm.activeTab {
        case .home: HomeView()
        case .shelf: ShelfView()
        case .clipboard: ClipboardView()
        case .tools: TimeView()
        case .notes: NotesTabView()
        case .camera: CameraTabView()
        case .browser: BrowserView()
        }
    }
}

private struct PanelHeader: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var prefs: Preferences
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) { tabs(IslandTab.leading) }
                .frame(maxWidth: .infinity, alignment: .leading)
            // Kameranın durduğu yer; imleç de görünmez, denetim konmaz.
            Color.clear.frame(width: vm.layout.notch.width)
            HStack(spacing: 2) {
                tabs(IslandTab.trailing)
                Spacer(minLength: 0)
                ForEach(IslandTab.utilities.filter(prefs.isTabEnabled)) { tab in
                    IconButton(symbol: tab.symbol, label: tab.title, target: 26, isOn: vm.activeTab == tab) { vm.select(tab) }
                }
                IconButton(
                    symbol: vm.isPinned ? "pin.fill" : "pin", label: vm.isPinned ? "Sabitlemeyi kaldır" : "Açık tut",
                    target: 26, isOn: vm.isPinned
                ) { vm.togglePin() }
                IconButton(symbol: "gearshape.fill", label: "Ayarlar", target: 26) {
                    vm.collapseNow()
                    NSApp.sendAction(#selector(AppDelegate.openSettings), to: nil, from: nil)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 10)
    }

    private func tabs(_ tabs: [IslandTab]) -> some View {
        ForEach(tabs.filter(prefs.isTabEnabled)) { tab in
            Chip(title: tab.title, isSelected: vm.activeTab == tab, namespace: namespace) { vm.select(tab) }
        }
    }
}
