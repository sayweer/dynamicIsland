import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DynamicIsland

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
    return calendar
}()

/// 25 Aralık 2026 Cuma, İstanbul saatiyle.
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 25) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func event(_ title: String, _ start: Date, minutes: Double = 30, allDay: Bool = false, id: String = "seri") -> AgendaEvent {
    AgendaEvent(identifier: id, title: title, start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay, color: .blue)
}

@Suite("Süreler")
struct CountdownTests {
    @Test("Kalan süre saatten hesaplanır, uyku araya girse de")
    func survivesSleep() {
        var countdown = Countdown(total: 600)
        countdown.start(at: at(10))
        #expect(countdown.remaining(at: at(10, 4)) == 360)
        #expect(countdown.remaining(at: at(12)) == 0)
    }

    @Test("Duraklatılan süre beklerken azalmaz")
    func pauseHolds() {
        var countdown = Countdown(total: 600)
        countdown.start(at: at(10))
        countdown.pause(at: at(10, 3))
        #expect(countdown.isPaused)
        #expect(countdown.remaining(at: at(15)) == 420)
        countdown.start(at: at(15))
        #expect(countdown.end == at(15, 7))
    }

    @Test("Ek süre hem işlerken hem dururken eklenir")
    func extend() {
        var running = Countdown(total: 60)
        running.start(at: at(10))
        running.extend(by: 300, at: at(10))
        #expect(running.remaining(at: at(10)) == 360)
        var idle = Countdown(total: 60)
        idle.extend(by: 300)
        #expect(idle.remaining() == 360)
        #expect(idle.isIdle)
    }

    @Test("Yeniden açılınca kaldığı yerden sürer")
    func codable() throws {
        var countdown = Countdown(total: 600)
        countdown.start(at: at(10))
        let restored = try JSONDecoder().decode(Countdown.self, from: JSONEncoder().encode(countdown))
        #expect(restored == countdown)
    }

    @Test("Geri sayım yalnız gerçekten bitince 00:00 yazar")
    func format() {
        #expect(TimerCenter.format(0.4, roundingUp: true) == "00:01")
        #expect(TimerCenter.format(0, roundingUp: true) == "00:00")
        #expect(TimerCenter.format(1500, roundingUp: true) == "25:00")
        #expect(TimerCenter.format(3725) == "1:02:05")
    }

    @Test("Kronometre durup devam eder")
    func stopwatch() {
        var watch = Stopwatch()
        watch.toggle(at: at(10))
        watch.toggle(at: at(10, 1))
        #expect(watch.elapsed(at: at(11)) == 60)
        watch.toggle(at: at(12))
        #expect(watch.elapsed(at: at(12, 1)) == 120)
    }
}

@Suite("Ajanda")
struct AgendaTests {
    @Test("Tekrarlayan etkinliğin her örneği ayrı kimlik taşır")
    func recurringIdentity() {
        #expect(event("Senkron", at(10)).id != event("Senkron", at(10, day: 26)).id)
    }

    @Test("Bitenler listeye girmez, tüm gün sürenler başta durur")
    func days() {
        let events = [event("Bitti", at(9)), event("Sonra", at(15)), event("İzin", at(0), minutes: 1440, allDay: true), event("Yarın", at(10, day: 26))]
        let days = Agenda.days(events, now: at(14), calendar: calendar)
        #expect(days.map { $0.events.map(\.title) } == [["İzin", "Sonra"], ["Yarın"]])
    }

    @Test("Dün başlayıp süren etkinlik bugünün altındadır")
    func overnight() {
        let days = Agenda.days([event("Gece vardiyası", at(22, day: 24), minutes: 600)], now: at(2), calendar: calendar)
        #expect(days.first?.date == calendar.startOfDay(for: at(2)))
    }

    @Test("Sıradaki etkinlik tüm gün süren olamaz")
    func next() {
        let events = [event("İzin", at(0), minutes: 1440, allDay: true), event("Öğleden sonra", at(16)), event("Sabah", at(9))]
        #expect(Agenda.next(events, now: at(12))?.title == "Öğleden sonra")
    }

    @Test("Anımsatıcılar: bugün, geciken, yaklaşan, tarihsiz")
    func reminders() {
        func item(_ title: String, _ due: Date?) -> AgendaReminder { AgendaReminder(id: title, title: title, due: due, hasTime: true) }
        let ordered = Agenda.ordered(
            [item("tarihsiz", nil), item("haftaya", at(9, day: 31)), item("geciken", at(9, day: 20)), item("bugün", at(18))],
            now: at(12), calendar: calendar
        )
        #expect(ordered.map(\.title) == ["bugün", "geciken", "haftaya", "tarihsiz"])
    }

    @Test("Saatsiz anımsatıcı gün bitmeden gecikmez")
    func overdue() {
        let today = AgendaReminder(id: "1", title: "", due: at(0), hasTime: false)
        #expect(!Agenda.isOverdue(today, now: at(23), calendar: calendar))
        #expect(Agenda.isOverdue(today, now: at(1, day: 26), calendar: calendar))
    }

    @Test("Toplantı bağlantısı hangi alanda olursa olsun bulunur", arguments: [
        ("Katılmak için: https://meet.google.com/abc-defg-hij", "meet.google.com"),
        ("https://us02web.zoom.us/j/123?pwd=x", "us02web.zoom.us"),
    ])
    func join(text: String, host: String) {
        #expect(Agenda.joinURL(in: [nil, "Oda 3", text])?.host == host)
    }

    @Test("Sıradan bağlantı ya da benzeyen alan adı katılma düğmesi çıkarmaz")
    func notMeeting() {
        #expect(Agenda.joinURL(in: ["https://example.com/doc", "https://notzoom.us/j/1"]) == nil)
    }
}

@Suite("Canlı etkinlik")
struct LiveActivityTests {
    private let meeting = event("Toplantı", at(12))

    @Test("Toplantı ancak on dakika kala öne geçer")
    func meetingLead() {
        let early = ActivityCenter.evaluate(.init(meeting: meeting, timer: .focus), now: at(11, 40))
        #expect(early.live == .timer(.focus))
        #expect(early.recheck == at(11, 50))
        let near = ActivityCenter.evaluate(.init(meeting: meeting, timer: .focus, isMusicPlaying: true), now: at(11, 52))
        #expect(near.live == .meeting(meeting))
        #expect(near.recheck == at(11, 59))
    }

    @Test("Başlayan toplantı üç dakika sonra çekilir")
    func meetingTail() {
        #expect(ActivityCenter.evaluate(.init(meeting: meeting), now: at(12, 2)).live == .meeting(meeting))
        #expect(ActivityCenter.evaluate(.init(meeting: meeting), now: at(12, 4)).live == nil)
    }

    @Test("Duraklatılan müzik bir süre kalır, sonra ada uyur")
    func pausedMusic() {
        let input = ActivityCenter.Input(musicPausedAt: at(12))
        #expect(ActivityCenter.evaluate(input, now: at(12).addingTimeInterval(30)).live == .music)
        #expect(ActivityCenter.evaluate(input, now: at(12, 1)).live == nil)
    }
}

@Suite("Ada geometrisi")
struct LayoutTests {
    private let layout = IslandLayout(notch: CGSize(width: 179, height: 32))

    @Test("Boş kanatla ada tam çentik kadardır")
    func rest() {
        let body = layout.body(for: .rest, tab: .home, wings: .none)
        #expect(body.width == 179 && body.height == 32 && body.offsetX == 0 && body.shoulder == 0)
    }

    @Test("Kanatlar büyürken çentik yerinde kalır")
    func offset() {
        let body = layout.body(for: .compact, tab: .home, wings: .init(leading: 74, trailing: 32))
        #expect(body.offsetX - body.width / 2 + 74 == -89.5)
    }

    @Test("Hiçbir hâl pencereden taşmaz", arguments: Preferences.IslandSizeMode.allCases)
    func fits(mode: Preferences.IslandSizeMode) {
        var layout = layout
        layout.maximum = mode.size
        layout.hasExtras = true
        let widest = IslandLayout.Wings(leading: IslandLayout.widestWing, trailing: IslandLayout.widestWing)
        for presentation in [IslandPresentation.rest, .compact, .peek, .drop, .open] {
            for tab in IslandTab.allCases {
                let body = layout.body(for: presentation, tab: tab, wings: widest, awake: true)
                #expect(body.width + 2 * body.shoulder <= layout.canvas.width)
                #expect(body.height <= layout.canvas.height)
                #expect(presentation != .open || body.height <= mode.size.height)
            }
        }
    }

    @Test("AirDrop yalnız dosyada ve sağ yarıdadır")
    func dropZone() {
        #expect(IslandLayout.dropZone(x: 100, width: 440, targets: [.shelf, .airDrop]) == .shelf)
        #expect(IslandLayout.dropZone(x: 300, width: 440, targets: [.shelf, .airDrop]) == .airDrop)
        #expect(IslandLayout.dropZone(x: 300, width: 440, targets: [.shelf]) == .shelf)
    }

    @Test("Raf kapalıyken ona hiçbir şey bırakılamaz")
    func dropWithoutShelf() {
        #expect(IslandLayout.dropZone(x: 100, width: 440, targets: [.airDrop]) == .airDrop)
        #expect(IslandLayout.dropZone(x: 100, width: 440, targets: []) == nil)
    }

    @Test("Bırakılan dosyanın adresi sonundaki boş baytla da çözülür", arguments: ["", "\0", "\n\0"])
    func dropAddress(tail: String) {
        #expect(DropUtilities.url(from: Data(("file:///usr/bin/perl" + tail).utf8))?.path == "/usr/bin/perl")
    }

    @Test("Boş ya da okunamayan bırakma adres üretmez")
    func dropNothing() {
        #expect(DropUtilities.url(from: Data()) == nil)
        #expect(DropUtilities.url(from: Data([0, 0])) == nil)
        #expect(DropUtilities.url(from: nil) == nil)
    }
}

@Suite("Tam ekran")
struct FullScreenTests {
    private func space(_ display: String, _ type: Int) -> [String: Any] {
        ["Display Identifier": display, "Current Space": ["type": type]]
    }

    @Test("Yalnız tam ekran gösteren ekran etkilenir")
    func perDisplay() {
        let spaces = [space("DIS", 4), space("DAHILI", 0)]
        #expect(FullScreenSpaces.isActive(display: "DIS", in: spaces))
        #expect(!FullScreenSpaces.isActive(display: "DAHILI", in: spaces))
    }

    @Test("Ekranlar alanı paylaşıyorsa tam ekran hepsini kaplar")
    func sharedSpaces() {
        #expect(FullScreenSpaces.isActive(display: "DAHILI", in: [space("Main", 4)]))
        #expect(!FullScreenSpaces.isActive(display: "DAHILI", in: [space("Main", 0)]))
    }

    @Test("Tanınmayan yanıt tam ekran sayılmaz")
    func unknown() {
        #expect(!FullScreenSpaces.isActive(display: "DAHILI", in: []))
        #expect(!FullScreenSpaces.isActive(display: "DAHILI", in: [["Display Identifier": "DAHILI"]]))
    }
}

@Suite("İmleç ve hareket")
struct PointerTests {
    @Test("Hızlı geçiş niyet sayılmaz, duran imleç sayılır")
    func intent() {
        var intent = HoverIntent()
        _ = intent.isPassing(at: .zero, time: 0)
        let fast = intent.isPassing(at: CGPoint(x: 20, y: 0), time: 0.01)
        let slow = intent.isPassing(at: CGPoint(x: 21, y: 0), time: 0.02)
        #expect(fast && !slow)
    }

    @Test("Bir kaydırma en fazla bir kez karar verir")
    func swipe() {
        var swipe = SwipeRecognizer()
        let decisions = [
            swipe.add(dx: 0, dy: 20, began: true), swipe.add(dx: 2, dy: 20, began: false),
            swipe.add(dx: 0, dy: 80, began: false), swipe.add(dx: -40, dy: 0, began: true),
        ]
        #expect(decisions == [nil, .down, nil, .left])
    }

    @Test("Kısa yol da uzun yol da taşar ama az")
    func damping() {
        #expect((0.5...0.75).contains(Motion.damping(travel: 40)))
        #expect((0.75...0.9).contains(Motion.damping(travel: 400)))
    }
}

@Suite("Pano içeriği")
struct ClipContentTests {
    @Test("Excel metni ve resmi birlikte koyar; metin saklanır")
    func spreadsheet() { #expect(ClipContent.choose(hasFiles: false, text: "A1\tB1", hasImage: true) == .text) }

    @Test("Tarayıcının görseli adresiyle gelir; görsel saklanır")
    func browserImage() { #expect(ClipContent.choose(hasFiles: false, text: "https://site.com/a.png", hasImage: true) == .image) }

    @Test("Boşluktan ibaret metin kayıt olmaz")
    func blank() { #expect(ClipContent.choose(hasFiles: false, text: " \n", hasImage: false) == .nothing) }

    @Test("Aramada i, ı, İ, I ve aksanlar aynıdır", arguments: ["ISPARTA", "ısparta", "İsparta", "isparta gulu"])
    func turkishSearch(query: String) { #expect(ClipContent.matches("Isparta gülü", query: query)) }

    @Test("Yalnız tek bir web adresi bağlantıdır")
    func links() {
        #expect(ClipContent.link(in: " https://swift.org ") != nil)
        #expect(ClipContent.link(in: "bak: https://swift.org") == nil)
        #expect(ClipContent.link(in: "file:///etc/hosts") == nil)
    }
}

@Suite("Eski veriler")
struct CompatibilityTests {
    @Test("0.4 sürümünün pano ve raf kayıtları açılır")
    func oldFiles() throws {
        let clip = #"[{"id":"6F1B1C52-7C1D-4C83-9B0B-0C4F1B8D9E10","date":1,"kind":"file","value":"/tmp/a.txt","contentKey":"file:/tmp/a.txt"}]"#
        let clips = try JSONDecoder().decode([ClipboardItem].self, from: Data(clip.utf8))
        #expect(clips[0].filePaths == ["/tmp/a.txt"] && !clips[0].isPinned)
        let shelf = #"[{"id":"6F1B1C52-7C1D-4C83-9B0B-0C4F1B8D9E10","date":1,"fileName":"a.txt","storedPath":"/tmp/a.txt"}]"#
        let items = try JSONDecoder().decode([ShelfItem].self, from: Data(shelf.utf8))
        #expect(!items[0].isReference && items[0].url.path == "/tmp/a.txt")
    }

    @Test("Eski sekme listesi yeni sekmelere taşınır")
    func tabs() {
        #expect(Preferences.migrateTabs("home,calendar,settings,notes") == ["home", "tools", "notes"])
        #expect(!Preferences.migrateTabs(nil).contains("browser"))
        #expect(Preferences.migrateTabs("home,browser").contains("browser"))
    }

    @Test("Geçici klasördeki dosya kopyalanır, Masaüstündeki kopyalanmaz")
    func transient() {
        #expect(ShelfManager.isTransient(FileManager.default.temporaryDirectory.appendingPathComponent("x.png")))
        #expect(!ShelfManager.isTransient(URL(fileURLWithPath: "/Users/biri/Desktop/x.png")))
    }
}

@Suite("Küçük kurallar")
struct SmallRuleTests {
    @Test("Tarih metinleri Türkçedir")
    func dates() {
        #expect(Format.day(at(0, day: 26), now: at(12), calendar: calendar) == "Yarın")
        #expect(Format.day(at(0, day: 27), now: at(12), calendar: calendar) == "Pazar")
        #expect(Format.countdown(to: at(12, 8), now: at(12)) == "8 dk")
        #expect(Format.countdown(to: at(12), now: at(12)) == "şimdi")
        #expect(Format.track(214) == "3:34")
        #expect(Format.daysLeft(-3) == "3 gün önce")
    }

    @Test("Saat dakikası her zaman iki hanelidir")
    func paddedMinutes() {
        let text = Format.time(Date(timeIntervalSince1970: 1_798_142_400))
        #expect(text.count == 5 && text.contains(":"))
    }

    @Test("Fiş bir kez, her pil eşiği bir kez haber verir")
    func power() {
        func state(_ level: Int, plugged: Bool = false) -> PowerMonitor.State { .init(level: level, isPluggedIn: plugged, isCharging: plugged) }
        #expect(PowerMonitor.event(from: state(50), to: state(50, plugged: true)) == .connected(level: 50))
        #expect(PowerMonitor.event(from: state(21), to: state(20)) == .low(level: 20))
        #expect(PowerMonitor.event(from: state(20), to: state(19)) == nil)
        #expect(PowerMonitor.event(from: state(21, plugged: true), to: state(20, plugged: true)) == nil)
    }

    @Test("Şarkının konumu saatle ilerler, süreyi aşmaz")
    func position() {
        let track = NowPlaying(title: "a", artist: "b", isPlaying: true, duration: 100, elapsed: 90, capturedAt: at(12), appName: "x")
        #expect(track.position(at: at(12).addingTimeInterval(5)) == 95)
        #expect(track.position(at: at(12, 5)) == 100)
        #expect(!track.toggled(at: at(12)).isPlaying)
    }
}
