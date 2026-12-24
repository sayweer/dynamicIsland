import AppKit
import Combine
import UserNotifications

/// Geri sayan tek bir süre. Kalan zaman değil bitiş anı saklanır; kalan hep saatten
/// hesaplanır. Uyku, yeniden başlatma ve gecikmiş zamanlayıcılar sonucu bozamaz.
struct Countdown: Codable, Equatable {
    private(set) var total: TimeInterval
    private(set) var end: Date?
    private var frozen: TimeInterval

    init(total: TimeInterval) {
        self.total = total
        frozen = total
    }

    var isRunning: Bool { end != nil }
    /// Başlamış ama duraklatılmış.
    var isPaused: Bool { end == nil && frozen < total }
    var isIdle: Bool { end == nil && frozen >= total }

    func remaining(at now: Date = Date()) -> TimeInterval {
        max(end.map { $0.timeIntervalSince(now) } ?? frozen, 0)
    }

    /// Kalan oran, 1…0.
    func fraction(at now: Date = Date()) -> Double {
        total > 0 ? min(remaining(at: now) / total, 1) : 0
    }

    mutating func start(at now: Date = Date()) {
        guard end == nil else { return }
        end = now.addingTimeInterval(frozen > 0 ? frozen : total)
    }

    mutating func pause(at now: Date = Date()) {
        guard end != nil else { return }
        frozen = remaining(at: now)
        end = nil
    }

    mutating func reset(total newTotal: TimeInterval? = nil) {
        self = Countdown(total: newTotal ?? total)
    }

    mutating func extend(by seconds: TimeInterval, at now: Date = Date()) {
        total += seconds
        if let end { self.end = max(end, now).addingTimeInterval(seconds) } else { frozen += seconds }
    }
}

struct Stopwatch: Codable, Equatable {
    private(set) var startedAt: Date?
    private var banked: TimeInterval = 0

    var isRunning: Bool { startedAt != nil }
    var isIdle: Bool { startedAt == nil && banked == 0 }

    func elapsed(at now: Date = Date()) -> TimeInterval {
        banked + (startedAt.map { max(now.timeIntervalSince($0), 0) } ?? 0)
    }

    mutating func toggle(at now: Date = Date()) {
        if startedAt == nil {
            startedAt = now
        } else {
            banked = elapsed(at: now)
            startedAt = nil
        }
    }

    mutating func reset() { self = Stopwatch() }
}

/// Odak turları, geri sayım ve kronometre. Boşta hiçbir zamanlayıcı çalışmaz; bir süre
/// işlerken de tek uyanış bitiş anındadır. Ekrandaki saniyeleri görünümler kendileri sayar.
@MainActor
final class TimerCenter: ObservableObject {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case focus, countdown, stopwatch
        var id: String { rawValue }
        var title: String {
            switch self {
            case .focus: return "Odak"
            case .countdown: return "Geri sayım"
            case .stopwatch: return "Kronometre"
            }
        }
    }

    enum Phase: String, Codable {
        case work, rest, longRest
        var title: String {
            switch self {
            case .work: return "Odak"
            case .rest: return "Mola"
            case .longRest: return "Uzun mola"
            }
        }
    }

    /// Biten bir süre; ada bunu kullanıcı yanıtlayana dek gösterir.
    struct Finish: Equatable {
        enum Kind: Equatable { case focus(round: Int, breakMinutes: Int), rest, countdown(minutes: Int) }
        let kind: Kind
        /// Mac uyurken dolduysa ne kadar geçtiği; vaktinde bittiyse 0.
        let late: TimeInterval
    }

    static let roundsPerSet = 4
    static let countdownPresets = [5, 10, 15, 25, 45, 60]
    /// Bundan geç fark edilen odak, başında durulmamış sayılır.
    private static let lateLimit: TimeInterval = 120

    @Published var mode: Mode { didSet { persist() } }
    @Published private(set) var focus: Countdown { didSet { changed() } }
    @Published private(set) var phase: Phase = .work { didSet { persist() } }
    /// Bu setteki tamamlanmış odak turları, 0…4.
    @Published private(set) var round = 0 { didSet { persist() } }
    @Published private(set) var countdown: Countdown { didSet { changed() } }
    @Published private(set) var stopwatch: Stopwatch { didSet { changed() } }
    @Published private(set) var focusesToday = 0

    @Published var workMinutes: Int { didSet { lengthChanged(key: "pomodoro.work", workMinutes) } }
    @Published var breakMinutes: Int { didSet { lengthChanged(key: "pomodoro.break", breakMinutes) } }

    let finished = PassthroughSubject<Finish, Never>()

    private var day = TimerCenter.today()
    private var wakeUp: Timer?
    private var awakeToken: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var ready = false

    private struct Saved: Codable {
        var mode: Mode, phase: Phase, round: Int
        var focus: Countdown, countdown: Countdown, stopwatch: Stopwatch
        var day: String, focusesToday: Int
    }

    init() {
        let defaults = UserDefaults.standard
        let work = defaults.integer(forKey: "pomodoro.work"), rest = defaults.integer(forKey: "pomodoro.break")
        workMinutes = work > 0 ? work : 25
        breakMinutes = rest > 0 ? rest : 5
        let saved = Persistence.load(Saved.self, from: "timers.json")
        mode = saved?.mode ?? .focus
        focus = saved?.focus ?? Countdown(total: TimeInterval((work > 0 ? work : 25) * 60))
        countdown = saved?.countdown ?? Countdown(total: 10 * 60)
        stopwatch = saved?.stopwatch ?? Stopwatch()
        phase = saved?.phase ?? .work
        round = saved?.round ?? 0
        if let saved, saved.day == day { focusesToday = saved.focusesToday }
        ready = true

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.settle() }
            .store(in: &cancellables)
    }

    deinit { wakeUp?.invalidate() }

    // MARK: - Görünümler için

    /// Kapalı adada gösterilecek süre: önce biten kazanır, kronometre en sonda gelir.
    var featured: Mode? {
        let candidates: [(Mode, Date)] = [(.focus, focus.end), (.countdown, countdown.end)]
            .compactMap { mode, end in end.map { (mode, $0) } }
        if let first = candidates.min(by: { $0.1 < $1.1 }) { return first.0 }
        if stopwatch.isRunning { return .stopwatch }
        if focus.isPaused { return .focus }
        if countdown.isPaused { return .countdown }
        return nil
    }

    func isRunning(_ mode: Mode) -> Bool {
        switch mode {
        case .focus: return focus.isRunning
        case .countdown: return countdown.isRunning
        case .stopwatch: return stopwatch.isRunning
        }
    }

    func isIdle(_ mode: Mode) -> Bool {
        switch mode {
        case .focus: return focus.isIdle
        case .countdown: return countdown.isIdle
        case .stopwatch: return stopwatch.isIdle
        }
    }

    func text(_ mode: Mode, at now: Date = Date()) -> String {
        switch mode {
        case .focus: return Self.format(focus.remaining(at: now), roundingUp: true)
        case .countdown: return Self.format(countdown.remaining(at: now), roundingUp: true)
        case .stopwatch: return Self.format(stopwatch.elapsed(at: now))
        }
    }

    /// Kalan oran, 1…0; kronometrede anlamı yok.
    func fraction(_ mode: Mode, at now: Date = Date()) -> Double {
        switch mode {
        case .focus: return focus.fraction(at: now)
        case .countdown: return countdown.fraction(at: now)
        case .stopwatch: return 1
        }
    }

    // MARK: - Denetimler

    func toggle(_ mode: Mode) {
        rolloverIfNeeded()
        switch mode {
        case .focus: focus.isRunning ? focus.pause() : focus.start()
        case .countdown: countdown.isRunning ? countdown.pause() : countdown.start()
        case .stopwatch: stopwatch.toggle()
        }
    }

    func reset(_ mode: Mode) {
        switch mode {
        case .focus:
            phase = .work
            focus.reset(total: TimeInterval(workMinutes * 60))
        case .countdown: countdown.reset()
        case .stopwatch: stopwatch.reset()
        }
    }

    func extend(_ mode: Mode, minutes: Int) {
        let seconds = TimeInterval(minutes * 60)
        if mode == .focus { focus.extend(by: seconds) } else { countdown.extend(by: seconds) }
    }

    func setCountdown(minutes: Int) {
        countdown.reset(total: TimeInterval(min(max(minutes, 1), 24 * 60) * 60))
    }

    var countdownMinutes: Int { Int(countdown.total / 60) }

    /// Molayı ya da odağı beklemeden bitirir; atlanan odak tamamlanmış sayılmaz.
    func skipPhase() {
        phase == .work ? beginRest(autostart: true) : beginWork(autostart: false)
    }

    func startWork() { beginWork(autostart: true) }

    /// "Biraz daha": bitmiş odağa ek süre. Tur zaten sayıldığı için geri alınır.
    func continueFocus(minutes: Int) {
        phase = .work
        round = max(round - 1, 0)
        focusesToday = max(focusesToday - 1, 0)
        focus.reset(total: TimeInterval(minutes * 60))
        focus.start()
    }

    func resetSet() {
        round = 0
        reset(.focus)
    }

    // MARK: - Bitişler

    /// Dolmuş süreleri kapatır. Zamanlayıcı ateşlenince, uyanınca ve açılışta, bitişi
    /// gösterecek ada hazır olduktan sonra çağrılır.
    func settle(now: Date = Date()) {
        if let end = focus.end, end <= now {
            let late = now.timeIntervalSince(end)
            finishFocus(late: late > Self.lateLimit ? late : 0)
        }
        if let end = countdown.end, end <= now {
            let late = now.timeIntervalSince(end), minutes = countdownMinutes
            countdown.reset()
            announce(.countdown(minutes: minutes), late: late > Self.lateLimit ? late : 0)
        }
        schedule()
    }

    private func finishFocus(late: TimeInterval) {
        guard phase == .work else {
            beginWork(autostart: false)
            announce(.rest, late: late)
            return
        }
        guard late == 0 else {
            // Kapak kapalıyken "biten" odak yaşanmadı: sayma, mola başlatma, bekle.
            beginWork(autostart: false)
            announce(.focus(round: round, breakMinutes: 0), late: late)
            return
        }
        rolloverIfNeeded()
        round = round >= Self.roundsPerSet ? 1 : round + 1
        focusesToday += 1
        beginRest(autostart: true)
        announce(.focus(round: round, breakMinutes: Int(focus.total / 60)), late: 0)
    }

    private func beginRest(autostart: Bool) {
        phase = round >= Self.roundsPerSet ? .longRest : .rest
        focus.reset(total: TimeInterval((phase == .longRest ? max(breakMinutes * 3, 15) : breakMinutes) * 60))
        if autostart { focus.start() }
    }

    /// Yeni odak hiçbir zaman kendiliğinden başlamaz: unutulan bir sayaç bütün gece
    /// çalıp hiç yaşanmamış turlar biriktiriyordu.
    private func beginWork(autostart: Bool) {
        if phase == .longRest { round = 0 }
        phase = .work
        focus.reset(total: TimeInterval(workMinutes * 60))
        if autostart { focus.start() }
    }

    private func announce(_ kind: Finish.Kind, late: TimeInterval) {
        if Preferences.shared.timerSound { NSSound(named: "Glass")?.play() }
        Preferences.shared.performHaptic(.levelChange)
        finished.send(Finish(kind: kind, late: late))
        if Preferences.shared.timerNotifications { notify(kind) }
    }

    private func notify(_ kind: Finish.Kind) {
        // Paket dışında (swift run) UNUserNotificationCenter çöküyor.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        switch kind {
        case .focus: content.title = "Odak süresi bitti"
        case .rest: content.title = "Mola bitti"
        case .countdown(let minutes): content.title = "\(minutes) dakika doldu"
        }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    // MARK: - İç işleyiş

    private func changed() {
        guard ready else { return }
        persist()
        schedule()
    }

    private func schedule() {
        wakeUp?.invalidate()
        wakeUp = nil
        let next = [focus.end, countdown.end].compactMap { $0 }.min()
        // Süre işlerken Mac boşta kaldığı için uyursa zil hiç çalmazdı.
        if next != nil, awakeToken == nil {
            awakeToken = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Zamanlayıcı işliyor")
        } else if next == nil, let token = awakeToken {
            ProcessInfo.processInfo.endActivity(token)
            awakeToken = nil
        }
        guard let next else { return }
        let timer = Timer(fire: max(next, Date()), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.settle() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        wakeUp = timer
    }

    private func lengthChanged(key: String, _ minutes: Int) {
        guard ready else { return }
        UserDefaults.standard.set(minutes, forKey: key)
        // Başlamamış tur yeni süreyi hemen gösterir; işleyen tur bozulmaz.
        if focus.isIdle, phase == .work { focus.reset(total: TimeInterval(workMinutes * 60)) }
    }

    private func rolloverIfNeeded() {
        let today = Self.today()
        guard day != today else { return }
        day = today
        focusesToday = 0
    }

    private func persist() {
        guard ready else { return }
        Persistence.save(
            Saved(mode: mode, phase: phase, round: round, focus: focus, countdown: countdown,
                  stopwatch: stopwatch, day: day, focusesToday: focusesToday),
            to: "timers.json"
        )
    }

    private static func today() -> String { Date().formatted(.iso8601.year().month().day()) }

    /// Geri sayımda yukarı yuvarlanır: "00:00" yalnız süre gerçekten dolunca görünür.
    nonisolated static func format(_ interval: TimeInterval, roundingUp: Bool = false) -> String {
        let total = max(Int(roundingUp ? (interval - 0.02).rounded(.up) : interval.rounded(.down)), 0)
        let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}
