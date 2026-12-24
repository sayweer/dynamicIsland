import AppKit
import Combine
import EventKit
import SwiftUI
import os

/// Önümüzdeki günlerin etkinlikleri ve açık anımsatıcılar. EventKit kendi kuyruğunda
/// okunur ve değer tiplerine çevrilir; takvim başka bir yerde değişince kendini tazeler.
@MainActor
final class CalendarManager: ObservableObject {
    enum Access {
        case unknown, granted, denied
    }

    @Published private(set) var eventAccess: Access = .unknown
    @Published private(set) var reminderAccess: Access = .unknown
    @Published private(set) var events: [AgendaEvent] = []
    @Published private(set) var reminders: [AgendaReminder] = []

    private let source = AgendaSource()
    private var cancellables: Set<AnyCancellable> = []

    init() {
        updateAccessFromSystem()
        let center = NotificationCenter.default
        Publishers.Merge3(
            center.publisher(for: .EKEventStoreChanged),
            center.publisher(for: .NSCalendarDayChanged),
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        )
        // Hesap eşitlenirken bildirim seli gelir; tek okumada birleştir.
        .debounce(for: .seconds(0.6), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in self?.refresh() }
        .store(in: &cancellables)
        refresh()
    }

    private func updateAccessFromSystem() {
        eventAccess = Self.access(for: .event)
        reminderAccess = Self.access(for: .reminder)
    }

    private static func access(for entity: EKEntityType) -> Access {
        let status = EKEventStore.authorizationStatus(for: entity)
        if status == .notDetermined { return .unknown }
        if #available(macOS 14.0, *) { return status == .fullAccess ? .granted : .denied }
        return status == .authorized ? .granted : .denied
    }

    /// İzin yalnız kullanıcı düğmeye basınca istenir; biri verilmese de diğeri çalışır.
    func requestAccessAndRefresh() {
        source.requestAccess(to: .event) { [weak self] in
            self?.source.requestAccess(to: .reminder) {
                self?.updateAccessFromSystem()
                self?.refresh()
            }
        }
    }

    func refresh() {
        // İzin Sistem Ayarları'ndan da değişmiş olabilir.
        updateAccessFromSystem()
        if eventAccess == .granted {
            source.loadEvents { [weak self] in self?.events = $0 }
        } else if !events.isEmpty {
            events = []
        }
        if reminderAccess == .granted {
            source.loadReminders { [weak self] in self?.reminders = $0 }
        } else if !reminders.isEmpty {
            reminders = []
        }
    }

    func complete(_ reminder: AgendaReminder) {
        reminders.removeAll { $0.id == reminder.id }
        // Kaydedilemediyse gerçek listeye dön; arayüz takvimle ayrışmasın.
        source.setCompleted(true, id: reminder.id) { [weak self] saved in if !saved { self?.refresh() } }
        UndoCenter.shared.offer("“\(reminder.title)” tamamlandı", undo: { [weak self] in
            self?.source.setCompleted(false, id: reminder.id) { _ in self?.refresh() }
        })
    }
}

/// EventKit erişiminin tek kapısı. Depo yalnız kendi seri kuyruğunda kullanılır.
private final class AgendaSource: @unchecked Sendable {
    private let store = EKEventStore()
    private let queue = DispatchQueue(label: "dynamicisland.agenda", qos: .userInitiated)
    private let log = Logger(subsystem: "com.opensource.DynamicIsland", category: "Calendar")

    func requestAccess(to entity: EKEntityType, completion: @escaping @MainActor () -> Void) {
        let handler: @Sendable (Bool, (any Error)?) -> Void = { _, _ in Task { @MainActor in completion() } }
        if #available(macOS 14.0, *) {
            entity == .event
                ? store.requestFullAccessToEvents(completion: handler)
                : store.requestFullAccessToReminders(completion: handler)
        } else {
            store.requestAccess(to: entity, completion: handler)
        }
    }

    func loadEvents(completion: @escaping @MainActor ([AgendaEvent]) -> Void) {
        queue.async { [store] in
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: Date())
            let end = calendar.date(byAdding: .day, value: Agenda.horizon, to: start) ?? start
            let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
                .filter { $0.status != .canceled }
                .map { event in
                    AgendaEvent(
                        identifier: event.eventIdentifier ?? event.calendarItemIdentifier,
                        title: event.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Adsız etkinlik",
                        start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                        // Silinmiş takvimlerde `calendar` nil dönebilir (IUO).
                        color: (event.calendar as EKCalendar?)?.cgColor.map { Color(cgColor: $0) } ?? Theme.Ink.secondary,
                        joinURL: Agenda.joinURL(in: [event.url?.absoluteString, event.location, event.notes])
                    )
                }
            Task { @MainActor in completion(events) }
        }
    }

    func loadReminders(completion: @escaping @MainActor ([AgendaReminder]) -> Void) {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { found in
            let items = (found ?? []).map { reminder -> AgendaReminder in
                let parts = reminder.dueDateComponents
                return AgendaReminder(
                    id: reminder.calendarItemIdentifier, title: reminder.title ?? "Anımsatıcı",
                    due: parts.flatMap { Calendar.current.date(from: $0) }, hasTime: parts?.hour != nil
                )
            }
            let ordered = Array(Agenda.ordered(items, now: Date()).prefix(20))
            Task { @MainActor in completion(ordered) }
        }
    }

    func setCompleted(_ completed: Bool, id: String, completion: @escaping @MainActor (Bool) -> Void) {
        queue.async { [store, log] in
            var saved = false
            if let reminder = store.calendarItem(withIdentifier: id) as? EKReminder {
                reminder.isCompleted = completed
                do {
                    try store.save(reminder, commit: true)
                    saved = true
                } catch {
                    log.error("Anımsatıcı tamamlanamadı: \(error.localizedDescription, privacy: .public)")
                }
            }
            Task { @MainActor in completion(saved) }
        }
    }
}
