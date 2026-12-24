import SwiftUI

/// Yanıt bekleyen küçük kart: süre doldu ya da toplantı başlıyor. Paneli açmaz, klavyeyi
/// almaz; yanıtlanmazsa kendiliğinden çekilir.
struct PeekView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var timers: TimerCenter
    @EnvironmentObject private var prefs: Preferences
    let dismiss: () -> Void
    @ViewState private var hop = 0

    var body: some View {
        HStack(spacing: 14) {
            MascotView(mood: mood, tint: prefs.accentColor, followsPointer: true, hop: hop)
                .frame(width: 28, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Text.bodyStrong).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                Text(detail).font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) { actions }
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: IslandLayout.peekSize.height)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { hop += 1 } }
        .accessibilityElement(children: .contain)
    }

    private var mood: MascotMood {
        if case .meeting = vm.alert { return .calm }
        return .happy
    }

    private var title: String {
        switch vm.alert {
        case .timer(let finish):
            switch finish.kind {
            case .focus: return "Odak bitti"
            case .rest: return "Mola bitti"
            case .countdown(let minutes): return "\(minutes) dakika doldu"
            }
        case .meeting(let event): return event.title
        case nil: return ""
        }
    }

    private var detail: String {
        switch vm.alert {
        case .timer(let finish):
            if finish.late > 0 { return "Mac uyurken, \(max(Int(finish.late / 60), 1)) dk önce" }
            switch finish.kind {
            case .focus(let round, let minutes): return "\(round)/\(TimerCenter.roundsPerSet) · \(minutes) dk mola başladı"
            case .rest: return "Sıradaki odak \(timers.workMinutes) dk"
            case .countdown: return "Geri sayım tamamlandı"
            }
        case .meeting(let event): return "\(Format.time(event.start)) · \(Format.until(event.start))"
        case nil: return ""
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch vm.alert {
        case .timer(let finish):
            switch finish.kind {
            case .focus where finish.late == 0:
                Button("+5 dk") { timers.continueFocus(minutes: 5); dismiss() }.buttonStyle(.secondaryCapsule)
                Button("Molaya geç", action: dismiss).buttonStyle(.primaryCapsule)
            case .focus, .rest:
                Button("Kapat", action: dismiss).buttonStyle(.secondaryCapsule)
                Button("Odağa başla") { timers.startWork(); dismiss() }.buttonStyle(.primaryCapsule)
            case .countdown:
                Button("+5 dk") {
                    timers.setCountdown(minutes: 5)
                    timers.toggle(.countdown)
                    dismiss()
                }
                .buttonStyle(.secondaryCapsule)
                Button("Tamam", action: dismiss).buttonStyle(.primaryCapsule)
            }
        case .meeting(let event):
            Button("Kapat", action: dismiss).buttonStyle(.secondaryCapsule)
            if let url = event.joinURL {
                Button("Katıl") { NSWorkspace.shared.open(url); dismiss() }.buttonStyle(.primaryCapsule)
            }
        case nil:
            EmptyView()
        }
    }
}
