import SwiftUI

/// EventKit nesnelerinden bağımsız etkinlik. `id` başlangıcı da içerir: tekrarlayan bir
/// etkinliğin bütün örnekleri aynı `eventIdentifier`'ı taşır ve listede birbirini ezerdi.
struct AgendaEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
    var joinURL: URL?

    init(identifier: String, title: String, start: Date, end: Date, isAllDay: Bool, color: Color, joinURL: URL? = nil) {
        id = "\(identifier)|\(start.timeIntervalSince1970)"
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.color = color
        self.joinURL = joinURL
    }
}

struct AgendaReminder: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    /// Yalnız tarih verilmişse saat gösterilmez; "00:00" uydurma olurdu.
    let hasTime: Bool
}

struct AgendaDay: Identifiable, Equatable {
    let date: Date
    var events: [AgendaEvent]
    var id: Date { date }
}

/// Ajandanın saf mantığı: hangi gün ne gösterilir, sırada ne var.
enum Agenda {
    static let horizon = 7

    /// Bugünden başlayarak dolu günler. Bitmiş etkinlikler listeye girmez.
    static func days(_ events: [AgendaEvent], now: Date, calendar: Calendar = .current) -> [AgendaDay] {
        let today = calendar.startOfDay(for: now)
        var groups: [Date: [AgendaEvent]] = [:]
        for event in events where event.end > now {
            // Dün başlayıp süren etkinlik bugünün işidir.
            groups[max(calendar.startOfDay(for: event.start), today), default: []].append(event)
        }
        return groups.keys.sorted().map { day in
            AgendaDay(date: day, events: (groups[day] ?? []).sorted {
                ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title)
            })
        }
    }

    /// Çentikte ve Şimdi sekmesinde gösterilecek etkinlik: süren ya da 24 saat içindeki ilk.
    static func next(_ events: [AgendaEvent], now: Date) -> AgendaEvent? {
        events
            .filter { !$0.isAllDay && $0.end > now && $0.start < now.addingTimeInterval(24 * 3600) }
            .min { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// Önce bugünküler, sonra yeni gecikenler, sonra önümüzdekiler, en sonda tarihsizler.
    static func ordered(_ reminders: [AgendaReminder], now: Date, calendar: Calendar = .current) -> [AgendaReminder] {
        func rank(_ item: AgendaReminder) -> (Int, TimeInterval) {
            guard let due = item.due else { return (3, 0) }
            if calendar.isDate(due, inSameDayAs: now) { return (0, due.timeIntervalSince(now)) }
            return due < now ? (1, now.timeIntervalSince(due)) : (2, due.timeIntervalSince(now))
        }
        return reminders.sorted { rank($0) < rank($1) }
    }

    /// Saati olmayan anımsatıcı bugün bitene dek gecikmiş sayılmaz.
    static func isOverdue(_ reminder: AgendaReminder, now: Date, calendar: Calendar = .current) -> Bool {
        guard let due = reminder.due else { return false }
        return reminder.hasTime ? due < now : due < calendar.startOfDay(for: now)
    }

    private static let meetingHosts = [
        "zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
        "whereby.com", "meet.jit.si", "facetime.apple.com",
    ]

    /// Toplantı bağlantısı takvime göre URL, konum ya da not alanında olabilir.
    static func joinURL(in fields: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in fields.compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                guard let url = match.url, url.scheme == "https" || url.scheme == "http",
                      let host = url.host?.lowercased() else { continue }
                if meetingHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}
