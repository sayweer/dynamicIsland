import SwiftUI

/// Şimdi: ne çalıyor, sırada ne var, en son ne kopyalandı.
struct HomeView: View {
    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 20) {
                NowPlayingPane()
                NextPane().frame(width: 240)
            }
            .frame(height: 132)
            LauncherRow().frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Çalan

private struct NowPlayingPane: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var music: MusicManager
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        HStack(spacing: 16) {
            Button {
                vm.collapseNow()
                music.openPlayer()
            } label: {
                CoverArt(size: 132, radius: Theme.Radius.cover)
            }
            .buttonStyle(PressStyle())
            .disabled(music.nowPlaying == nil)
            .accessibilityLabel(music.nowPlaying.map { "\($0.appName) uygulamasını aç" } ?? "Çalan bir şey yok")
            if let track = music.nowPlaying {
                playing(track)
            } else {
                silence
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func playing(_ track: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(track.title).font(Theme.Text.title).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                .help(track.title)
            Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Theme.Text.body).foregroundStyle(Theme.Ink.secondary).lineLimit(1)
                .padding(.top, 2)
            Spacer(minLength: 6)
            if track.canSeek {
                SeekBar(track: track)
            } else {
                Text(music.issue == .browserJavaScriptDisabled ? "Süre için tarayıcıda Apple Events izni gerekir" : "Canlı")
                    .font(Theme.Text.label).foregroundStyle(Theme.Ink.tertiary)
            }
            HStack(spacing: 8) {
                IconButton(symbol: "backward.fill", label: "Önceki parça", size: 14, target: 32) { music.previousTrack() }
                Button { music.playPause() } label: {
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Theme.Ink.primary))
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(track.isPlaying ? "Duraklat" : "Oynat")
                IconButton(symbol: "forward.fill", label: "Sonraki parça", size: 14, target: 32) { music.nextTrack() }
                Spacer(minLength: 0)
                Text(track.appName).font(Theme.Text.label).foregroundStyle(Theme.Ink.tertiary).lineLimit(1)
                // Kapak varken karakter burada dans eder; yokken kapağın yerindedir.
                if music.artwork != nil {
                    MascotView(mood: track.isPlaying ? (prefs.showEqualizer ? .listening : .calm) : .paused, tint: prefs.accentColor, followsPointer: true)
                        .frame(width: 17, height: 28)
                }
            }
            .padding(.leading, -8)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var silence: some View {
        VStack(alignment: .leading, spacing: 4) {
            if music.issue == .automationDenied {
                // İzin yokken "çalmıyor" demek yanıltıcı olur.
                Text("Otomasyon izni gerekli").font(Theme.Text.title).foregroundStyle(Theme.Ink.primary)
                Text("Uyumluluk modu, oynatıcıyı okumak için izin ister.")
                    .font(Theme.Text.body).foregroundStyle(Theme.Ink.secondary)
                Button("Sistem Ayarları'nı aç") { SystemSettingsPane.automation.open() }
                    .buttonStyle(.secondaryCapsule).padding(.top, 6)
            } else {
                Text("Şu an sessiz").font(Theme.Text.title).foregroundStyle(Theme.Ink.primary)
                Text("Müzik ya da video başlayınca burada görünür.")
                    .font(Theme.Text.body).foregroundStyle(Theme.Ink.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Konum saatten hesaplanır. Çubuk ince görünür ama 20 pt yüksekliğinde tutulur;
/// sürüklerken varılacak süre yazar.
private struct SeekBar: View {
    @EnvironmentObject private var music: MusicManager
    @EnvironmentObject private var prefs: Preferences
    let track: NowPlaying
    @ViewState private var dragged: Double?
    @ViewState private var isHovering = false

    var body: some View {
        TimelineView(.periodic(from: track.capturedAt, by: track.isPlaying ? 0.5 : 3600)) { context in
            let fraction = dragged ?? track.fraction(at: context.date)
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    ProgressTrack(fraction: fraction, tint: prefs.accentColor, height: isHovering || dragged != nil ? 7 : 4)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { dragged = position($0, in: geometry.size.width) }
                                .onEnded {
                                    music.seek(toFraction: position($0, in: geometry.size.width))
                                    dragged = nil
                                }
                        )
                }
                .frame(height: 20)
                HStack {
                    Text(Format.track(fraction * track.duration))
                    Spacer()
                    Text("-" + Format.track((1 - fraction) * track.duration))
                }
                .font(Theme.Text.micro)
                .foregroundStyle(dragged == nil ? Theme.Ink.tertiary : Theme.Ink.primary)
                .offset(y: -2)
            }
        }
        .islandHover { isHovering = $0 }
        .animation(Motion.quick, value: isHovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Konum")
        .accessibilityValue("\(Format.track(track.position())) / \(Format.track(track.duration))")
        .accessibilityAdjustableAction { direction in
            let step = (direction == .increment ? 10 : -10) / track.duration
            music.seek(toFraction: track.fraction() + step)
        }
    }

    private func position(_ value: DragGesture.Value, in width: CGFloat) -> Double {
        width > 0 ? Double(min(max(value.location.x / width, 0), 1)) : 0
    }
}

// MARK: - Sırada

private struct NextPane: View {
    @EnvironmentObject private var calendar: CalendarManager
    @EnvironmentObject private var clipboard: ClipboardManager
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimerRow().frame(height: 44)
            if calendar.eventAccess == .granted {
                separator
                TimelineView(.everyMinute) { context in
                    EventRow(event: Agenda.next(calendar.events, now: context.date), now: context.date)
                }
                .frame(height: 43)
            }
            if prefs.isTabEnabled(.clipboard), let clip = clipboard.items.first {
                separator
                LastClipRow(item: clip).frame(height: 43)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var separator: some View { Theme.Surface.hairline.frame(height: 1) }
}

private struct TimerRow: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var timers: TimerCenter

    var body: some View {
        if let mode = timers.featured {
            HStack(spacing: 8) {
                Image(systemName: timers.symbol(mode)).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Ink.tertiary).frame(width: 16)
                SecondsView(isRunning: timers.isRunning(mode)) { now in
                    Text(timers.text(mode, at: now))
                        .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.Ink.primary)
                }
                Text(mode == .focus ? timers.phase.title : mode.title).font(Theme.Text.label).foregroundStyle(Theme.Ink.tertiary)
                Spacer(minLength: 0)
                IconButton(
                    symbol: timers.isRunning(mode) ? "pause.fill" : "play.fill",
                    label: timers.isRunning(mode) ? "Duraklat" : "Sürdür"
                ) { timers.toggle(mode) }
            }
            .contentShape(Rectangle())
            .onTapGesture { vm.select(.tools) }
        } else {
            HStack(spacing: 6) {
                Button { timers.toggle(.focus) } label: { Text("Odak \(timers.workMinutes)") }
                    .buttonStyle(.secondaryCapsule)
                ForEach([5, 10], id: \.self) { minutes in
                    Button("\(minutes) dk") {
                        timers.setCountdown(minutes: minutes)
                        timers.toggle(.countdown)
                    }
                    .buttonStyle(.secondaryCapsule)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct EventRow: View {
    @EnvironmentObject private var vm: NotchViewModel
    let event: AgendaEvent?
    let now: Date

    var body: some View {
        if let event {
            HStack(spacing: 8) {
                Capsule().fill(event.color).frame(width: 3, height: 26).frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                    Text(when(event)).font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let url = event.joinURL, event.start.timeIntervalSince(now) < 15 * 60 {
                    Button("Katıl") {
                        vm.collapseNow()
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.primaryCapsule)
                }
            }
        } else {
            Text("Yaklaşan etkinlik yok").font(Theme.Text.label).foregroundStyle(Theme.Ink.tertiary)
                .frame(maxHeight: .infinity)
        }
    }

    private func when(_ event: AgendaEvent) -> String {
        if event.start <= now { return "Sürüyor · bitiş \(Format.time(event.end))" }
        return "\(Format.time(event.start)) · \(Format.until(event.start, now: now))"
    }
}

private struct LastClipRow: View {
    @EnvironmentObject private var clipboard: ClipboardManager
    let item: ClipboardItem
    @ViewState private var copied = false

    var body: some View {
        Button {
            guard clipboard.copy(item) else { return }
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: copied ? "checkmark" : item.kind.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(copied ? Theme.Ink.primary : Theme.Ink.tertiary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title.replacingOccurrences(of: "\n", with: " "))
                        .font(Theme.Text.body).foregroundStyle(Theme.Ink.primary).lineLimit(1).truncationMode(item.kind == .file ? .middle : .tail)
                    Text(copied ? "Kopyalandı" : "Son kopyalanan · \(Format.ago(item.date))")
                        .font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Son kopyalananı yeniden kopyala: \(item.title)")
    }
}

// MARK: - Kısayollar ve raf

private struct LauncherRow: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var shortcuts: AppShortcutsStore
    @EnvironmentObject private var shelf: ShelfManager
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        HStack(spacing: 6) {
            ForEach(shortcuts.shortcuts.prefix(9)) { shortcut in
                Button {
                    vm.collapseNow()
                    shortcuts.launch(shortcut)
                } label: {
                    Image(nsImage: shortcuts.icon(for: shortcut)).resizable().frame(width: 32, height: 32)
                }
                .buttonStyle(PressStyle())
                .help(shortcut.name)
                .accessibilityLabel("\(shortcut.name) uygulamasını aç")
                .contextMenu { Button("Kaldır") { shortcuts.remove(shortcut) } }
            }
            if shortcuts.shortcuts.isEmpty {
                Button("Uygulama kısayolu ekle") { add() }.buttonStyle(.secondaryCapsule)
            } else if shortcuts.shortcuts.count < 9 {
                IconButton(symbol: "plus", label: "Uygulama kısayolu ekle") { add() }
            }
            Spacer(minLength: 0)
            if prefs.isTabEnabled(.shelf) { shelfStrip }
        }
    }

    private func add() {
        // Dosya penceresi panelin altında kalmasın.
        vm.collapseNow()
        shortcuts.addViaOpenPanel()
    }

    @ViewBuilder
    private var shelfStrip: some View {
        if shelf.items.isEmpty {
            Label("Dosyaları çentiğe sürükleyin, burada beklesin", systemImage: "tray.and.arrow.down")
                .font(Theme.Text.label).foregroundStyle(Theme.Ink.tertiary)
        } else {
            Button { vm.select(.shelf) } label: {
                HStack(spacing: 8) {
                    HStack(spacing: -10) {
                        ForEach(shelf.items.prefix(4)) { item in FileThumbnail(item: item, size: 28) }
                    }
                    Text("Rafta \(shelf.items.count)").font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
    }
}

extension ClipboardItem.Kind {
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .file: return "doc"
        case .image: return "photo"
        }
    }
}
