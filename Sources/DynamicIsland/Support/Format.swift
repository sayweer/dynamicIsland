import Foundation

/// Arayüzdeki bütün tarih ve süre metinleri. Dil sabittir: sistem İngilizce olsa da
/// Türkçe bir arayüzün ortasında "Thu" yazmamalı.
enum Format {
    static let locale = Locale(identifier: "tr_TR")

    private static let style = Date.FormatStyle(locale: locale)

    static func time(_ date: Date) -> String {
        date.formatted(style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// "Bugün", "Yarın", "Cumartesi"; bir haftadan uzaksa "3 Ocak".
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch dayDistance(from: now, to: date, calendar: calendar) {
        case -1: return "Dün"
        case 0: return "Bugün"
        case 1: return "Yarın"
        case 2...6: return date.formatted(style.weekday(.wide))
        default: return date.formatted(style.day().month(.wide))
        }
    }

    /// Geçmiş bir an: "şimdi", "5 dk önce", "14:20", "dün 14:20", "12 Ara".
    static func ago(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "şimdi" }
        if minutes < 60 { return "\(minutes) dk önce" }
        switch dayDistance(from: now, to: date, calendar: calendar) {
        case 0: return time(date)
        case -1: return "dün \(time(date))"
        default: return date.formatted(style.day().month(.abbreviated))
        }
    }

    /// Gelecek bir an: "12 dk sonra", "3 sa sonra", "şimdi".
    static func until(_ date: Date, now: Date = Date()) -> String {
        let text = countdown(to: date, now: now)
        return text == "şimdi" ? text : "\(text) sonra"
    }

    /// Kısa kalan süre: "8 dk", "3 sa", "şimdi". Dakika yukarı yuvarlanır; başlamasına
    /// 30 saniye kala "0 dk" yazmasın.
    static func countdown(to date: Date, now: Date = Date()) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "şimdi" }
        if minutes < 60 { return "\(minutes) dk" }
        return "\(Int((Double(minutes) / 60).rounded())) sa"
    }

    static func daysLeft(_ days: Int) -> String {
        switch days {
        case ..<(-1): return "\(-days) gün önce"
        case -1: return "dün"
        case 0: return "bugün"
        case 1: return "yarın"
        default: return "\(days) gün"
        }
    }

    /// Şarkı süresi: "3:34", "1:02:10". Zamanlayıcının aksine baştaki sıfır yazılmaz.
    static func track(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    private static func dayDistance(from now: Date, to date: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
