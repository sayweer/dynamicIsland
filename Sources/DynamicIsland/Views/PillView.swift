import SwiftUI

/// Kapalı ada: çentiğin solunda bilgi, sağında karakter. Karakter hâl değiştirirken yerinde
/// kalır; müzik başlayınca uyanır, süre işlerken dokunaçları kısalır, bitince uykuya dalar.
struct PillView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var music: MusicManager
    @EnvironmentObject private var timers: TimerCenter
    @EnvironmentObject private var power: PowerMonitor
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        HStack(spacing: 0) {
            leading
                .frame(width: vm.wings.leading, height: vm.layout.notch.height)
                .clipped()
            Color.clear.frame(width: vm.layout.notch.width)
            trailing
                .frame(width: vm.wings.trailing, height: vm.layout.notch.height)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { vm.expand(by: .keyboard) }
    }

    // MARK: - Sol kanat

    @ViewBuilder
    private var leading: some View {
        if !vm.wings.isEmpty {
            switch vm.closed {
            case .rest(.clock):
                TimelineView(.everyMinute) { context in fact(Format.time(context.date)) }
            case .rest:
                EmptyView()
            case .live(.music):
                cover.padding(.leading, 10).padding(.trailing, 8).transition(.handoff)
            case .live(.timer(let mode)):
                timer(mode).transition(.handoff)
            case .live(.meeting(let event)):
                TimelineView(.everyMinute) { _ in
                    HStack(spacing: 5) {
                        Capsule().fill(event.color).frame(width: 3, height: 13)
                        fact(Format.countdown(to: event.start))
                    }
                }
                .transition(.handoff)
            case .announcement(.track(let title, let artist)):
                HStack(spacing: 8) {
                    cover
                    (Text(title).foregroundColor(Theme.Ink.primary)
                        + Text(artist.isEmpty ? "" : "  \(artist)").foregroundColor(Theme.Ink.secondary))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.leading, 10).padding(.trailing, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.handoff)
            case .announcement(.power(let event)):
                power(event).transition(.handoff)
            case .announcement(.shelved(let count)):
                HStack(spacing: 4) {
                    Image(systemName: "tray.full.fill").font(.system(size: 10)).foregroundStyle(Theme.Ink.secondary)
                    fact("+\(count)")
                }
                .transition(.handoff)
            }
        }
    }

    private func fact(_ text: String, ink: Color = Theme.Ink.primary) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
    }

    private var cover: some View {
        CoverArt(size: 20, radius: 5)
            .opacity(music.nowPlaying?.isPlaying == false ? 0.45 : 1)
    }

    private func timer(_ mode: TimerCenter.Mode) -> some View {
        let running = timers.isRunning(mode)
        return HStack(spacing: 4) {
            Image(systemName: running ? timers.symbol(mode) : "pause.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.Ink.tertiary)
            SecondsView(isRunning: running) { now in
                fact(timers.text(mode, at: now), ink: running ? Theme.Ink.primary : Theme.Ink.tertiary)
            }
        }
    }

    private func power(_ event: PowerMonitor.Event) -> some View {
        HStack(spacing: 4) {
            switch event {
            case .connected(let level):
                Image(systemName: "bolt.fill").font(.system(size: 10)).foregroundStyle(Theme.Ink.primary)
                fact("%\(level)")
            case .low(let level):
                Image(systemName: "battery.25").font(.system(size: 12)).foregroundStyle(Theme.attention)
                fact("%\(level)", ink: Theme.attention)
            }
        }
    }

    // MARK: - Sağ kanat

    @ViewBuilder
    private var trailing: some View {
        if vm.wings.trailing > 0 {
            if vm.closed == .rest(.clock) {
                if let level = power.state?.level { fact("%\(level)", ink: level <= 20 ? Theme.attention : Theme.Ink.primary) }
            } else {
                creature.frame(width: 14, height: 22)
            }
        }
    }

    @ViewBuilder
    private var creature: some View {
        if case .live(.timer(let mode)) = vm.closed, mode != .stopwatch, timers.isRunning(mode) {
            SecondsView(isRunning: true) { now in
                MascotView(mood: .focus(remaining: timers.fraction(mode, at: now)), tint: prefs.accentColor)
            }
        } else {
            MascotView(mood: mood, tint: prefs.accentColor, followsPointer: vm.isAwake)
        }
    }

    private var mood: MascotMood {
        switch vm.closed {
        case .rest: return vm.isAwake ? .calm : .sleepy
        case .live(.music), .announcement(.track):
            guard music.nowPlaying?.isPlaying == true else { return .paused }
            return prefs.showEqualizer ? .listening : .calm
        case .live(.timer(let mode)): return timers.isRunning(mode) ? .calm : .paused
        case .live(.meeting): return .calm
        case .announcement(.power(.connected)), .announcement(.shelved): return .happy
        case .announcement(.power(.low)): return .paused
        }
    }

    // MARK: - Ekran okuyucu

    private var spokenSummary: String {
        switch vm.closed {
        case .rest: return "Dynamic Island"
        case .live(.music), .announcement(.track):
            return music.nowPlaying.map { "Dynamic Island, \($0.isPlaying ? "çalıyor" : "duraklatıldı"): \($0.title), \($0.artist)" }
                ?? "Dynamic Island"
        case .live(.timer(let mode)): return "Dynamic Island, \(mode.title): \(timers.text(mode))"
        case .live(.meeting(let event)): return "Dynamic Island, toplantı \(Format.until(event.start)): \(event.title)"
        case .announcement(.power(.connected(let level))): return "Dynamic Island, şarj oluyor, yüzde \(level)"
        case .announcement(.power(.low(let level))): return "Dynamic Island, pil az, yüzde \(level)"
        case .announcement(.shelved(let count)): return "Dynamic Island, rafa \(count) öğe eklendi"
        }
    }
}

/// Yalnız gerekirken saniyede bir çizilen içerik. Duran bir sayaç işlemci harcamaz.
struct SecondsView<Content: View>: View {
    let isRunning: Bool
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if isRunning {
            // Yarım saniyelik adım: bitiş anı saniye başına denk gelmese de rakam atlamaz.
            TimelineView(.periodic(from: .now, by: 0.5)) { content($0.date) }
        } else {
            content(Date())
        }
    }
}

/// Şarkının kapağı; yoksa logonun kendi zemini üzerinde karakter.
struct CoverArt: View {
    @EnvironmentObject private var music: MusicManager
    @EnvironmentObject private var prefs: Preferences
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            if let artwork = music.artwork {
                Image(nsImage: artwork.image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .transition(.opacity)
                    .id(artwork.id)
            } else {
                Theme.Surface.well
                if size >= 60 {
                    MascotView(mood: mood, tint: prefs.accentColor, followsPointer: true)
                        .frame(width: size * 0.36, height: size * 0.56)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(Theme.Ink.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(Motion.standard, value: music.artwork?.id)
        .accessibilityHidden(true)
    }

    private var mood: MascotMood {
        guard let track = music.nowPlaying else { return .sleepy }
        return track.isPlaying ? (prefs.showEqualizer ? .listening : .calm) : .paused
    }
}

extension TimerCenter {
    func symbol(_ mode: Mode) -> String {
        switch mode {
        case .focus: return phase == .work ? "scope" : "cup.and.saucer.fill"
        case .countdown: return "timer"
        case .stopwatch: return "stopwatch"
        }
    }
}
