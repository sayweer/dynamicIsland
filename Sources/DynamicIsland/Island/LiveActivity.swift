import AppKit
import Combine
import SwiftUI

/// Kapalı adada süren iş. Sol kanat bilgisini, sağ kanat karakterin hâlini belirler.
enum LiveActivity: Equatable {
    case meeting(AgendaEvent)
    case timer(TimerCenter.Mode)
    case music
}

/// Birkaç saniyeliğine kanada yazılan haber. Altına panel açılmaz, hiçbir şeyi örtmez.
enum Announcement: Equatable {
    case track(title: String, artist: String)
    case power(PowerMonitor.Event)
    case shelved(Int)

    var duration: TimeInterval {
        switch self {
        case .track: return 3.2
        case .power(.low): return 6
        case .power: return 2.8
        case .shelved: return 2
        }
    }
}

/// Kullanıcıdan yanıt bekleyen küçük kart.
enum IslandAlert: Equatable {
    case timer(TimerCenter.Finish)
    case meeting(AgendaEvent)

    /// Yanıtlanmazsa ne zaman kendiliğinden çekileceği.
    var duration: TimeInterval {
        switch self {
        case .timer: return 60
        case .meeting: return 25
        }
    }
}

/// Kapalı adanın kanatlarında duran şey.
enum ClosedContent: Equatable {
    case rest(Preferences.RestContent)
    case live(LiveActivity)
    case announcement(Announcement)
}

/// Kapalı adanın ne göstereceğine karar veren tek yer. Yoklama yapmaz: her kaynak
/// değiştiğinde ve bir sonraki sınırda (toplantıya 10 dakika kala gibi) bir kez çalışır.
@MainActor
final class ActivityCenter {
    var onChange: ((ClosedContent, IslandAlert?) -> Void)?

    /// Kartın üzerinde imleç varken süre işlemez; kullanıcı okuyordur.
    var isAlertHeld = false { didSet { if oldValue, !isAlertHeld { rearmAlert() } } }

    private let music: MusicManager
    private let timers: TimerCenter
    private let calendar: CalendarManager
    private let prefs = Preferences.shared

    private var announcement: Announcement?
    private var alert: IslandAlert?
    private var pausedAt: Date?
    private var announcedMeetings: Set<String> = []
    private var dismissedMeetings: Set<String> = []
    private var boundary: Timer?
    private var announcementEnd: DispatchWorkItem?
    private var alertEnd: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    init(music: MusicManager, timers: TimerCenter, calendar: CalendarManager, power: PowerMonitor) {
        self.music = music
        self.timers = timers
        self.calendar = calendar

        // `@Published` değeri yazılmadan önce haber verir; bir tur bekleyip taze değer okunur.
        Publishers.Merge4(
            music.$nowPlaying.map { _ in () },
            timers.objectWillChange.map { _ in () },
            calendar.$events.map { _ in () },
            prefs.objectWillChange.map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.refresh() }
        .store(in: &cancellables)

        music.$nowPlaying
            .map { $0?.isPlaying ?? false }
            .removeDuplicates()
            .sink { [weak self] playing in self?.pausedAt = playing ? nil : Date() }
            .store(in: &cancellables)

        music.trackChanged
            .sink { [weak self] track in
                guard let self, self.prefs.announcesTracks, self.prefs.liveMusic else { return }
                self.announce(.track(title: track.title, artist: track.artist))
            }
            .store(in: &cancellables)

        power.events
            .sink { [weak self] event in
                guard let self, self.prefs.livePower else { return }
                self.announce(.power(event))
            }
            .store(in: &cancellables)

        timers.finished
            .sink { [weak self] finish in self?.present(.timer(finish)) }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
    }

    deinit { boundary?.invalidate() }

    // MARK: - Haberler ve kartlar

    func announce(_ new: Announcement) {
        announcementEnd?.cancel()
        announcement = new
        let work = DispatchWorkItem { [weak self] in
            self?.announcement = nil
            self?.publish()
        }
        announcementEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + new.duration, execute: work)
        publish()
    }

    func present(_ new: IslandAlert) {
        alert = new
        rearmAlert()
        publish()
    }

    /// Kullanıcı yanıtladı: o toplantı kanattan da kalkar.
    func dismissAlert() {
        if case .meeting(let event) = alert { dismissedMeetings.insert(event.id) }
        clearAlert()
    }

    /// Kart çekilir ama yanıt sayılmaz: süresi dolmuş ya da panel açılmıştır.
    func clearAlert() {
        alertEnd?.cancel()
        alert = nil
        refresh()
    }

    private func rearmAlert() {
        alertEnd?.cancel()
        guard let alert, !isAlertHeld else { return }
        let work = DispatchWorkItem { [weak self] in self?.clearAlert() }
        alertEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + alert.duration, execute: work)
    }

    // MARK: - Süren etkinlik

    struct Input {
        var meeting: AgendaEvent?
        var timer: TimerCenter.Mode?
        var isMusicPlaying = false
        /// Parça varken duraklatıldığı an.
        var musicPausedAt: Date?
    }

    /// Toplantı kanada bu kadar önce gelir, kart bu kadar önce çıkar, başladıktan bu kadar
    /// sonra çekilir.
    nonisolated static let meetingLead: TimeInterval = 10 * 60
    nonisolated static let meetingCard: TimeInterval = 60
    nonisolated static let meetingTail: TimeInterval = 3 * 60
    /// Duraklatılan müzik hemen kaybolmaz; devam ettirmek bir dokunuş uzakta kalır.
    nonisolated static let musicLinger: TimeInterval = 45

    /// Öncelik: yaklaşan toplantı, süre, müzik. `recheck` sonucun kendiliğinden değişeceği an.
    nonisolated static func evaluate(_ input: Input, now: Date) -> (live: LiveActivity?, recheck: Date?) {
        var boundaries: [Date] = []
        var live: LiveActivity?
        if let meeting = input.meeting {
            let opens = meeting.start.addingTimeInterval(-meetingLead)
            let closes = min(meeting.start.addingTimeInterval(meetingTail), meeting.end)
            boundaries += [opens, meeting.start.addingTimeInterval(-meetingCard), meeting.start, closes]
            if now >= opens, now < closes { live = .meeting(meeting) }
        }
        if live == nil, let timer = input.timer { live = .timer(timer) }
        if input.isMusicPlaying {
            if live == nil { live = .music }
        } else if let pausedAt = input.musicPausedAt {
            let ends = pausedAt.addingTimeInterval(musicLinger)
            boundaries.append(ends)
            if live == nil, now < ends { live = .music }
        }
        return (live, boundaries.filter { $0 > now }.min())
    }

    private var live: LiveActivity?

    func refresh(now: Date = Date()) {
        // Süren toplantı değil, başlangıcı yakın olan önemlidir: uzun bir toplantının
        // içindeyken bir sonrakinin haberi kaçmasın.
        let meeting = prefs.liveMeetings
            ? calendar.events
                .filter { !$0.isAllDay && $0.start.addingTimeInterval(Self.meetingTail) > now && !dismissedMeetings.contains($0.id) }
                .min { $0.start < $1.start }
            : nil
        let input = Input(
            meeting: meeting,
            timer: prefs.liveTimers ? timers.featured : nil,
            isMusicPlaying: prefs.liveMusic && (music.nowPlaying?.isPlaying ?? false),
            musicPausedAt: prefs.liveMusic && music.nowPlaying != nil ? pausedAt : nil
        )
        let result = Self.evaluate(input, now: now)
        live = result.live
        schedule(result.recheck)

        if let meeting, !announcedMeetings.contains(meeting.id),
           now >= meeting.start.addingTimeInterval(-Self.meetingCard),
           now < meeting.start.addingTimeInterval(Self.meetingTail) {
            announcedMeetings.insert(meeting.id)
            present(.meeting(meeting))
            return
        }
        publish()
    }

    private func schedule(_ date: Date?) {
        boundary?.invalidate()
        boundary = nil
        guard let date else { return }
        let timer = Timer(fire: date.addingTimeInterval(0.05), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        boundary = timer
    }

    private func publish() {
        let content: ClosedContent
        if let announcement {
            content = .announcement(announcement)
        } else if let live {
            content = .live(live)
        } else {
            content = .rest(prefs.restContent)
        }
        onChange?(content, alert)
    }
}
