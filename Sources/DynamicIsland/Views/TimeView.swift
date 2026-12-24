import SwiftUI

/// Zaman: solda tek bir sayaç (odak, geri sayım, kronometre), sağda ajanda.
struct TimeView: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 20) {
                TimerPane().frame(width: 262, alignment: .leading)
                Theme.Surface.hairline.frame(width: 1)
                AgendaPane()
            }
            if !prefs.enabledCards.isEmpty { ExtrasRow().frame(height: 40) }
        }
    }
}

// MARK: - Sayaç

private struct TimerPane: View {
    @EnvironmentObject private var timers: TimerCenter
    @EnvironmentObject private var prefs: Preferences

    private var mode: TimerCenter.Mode { timers.mode }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChipPicker(options: TimerCenter.Mode.allCases, selection: $timers.mode) { $0.title }
                .padding(.leading, -8)
            Spacer(minLength: 0)
            SecondsView(isRunning: timers.isRunning(mode)) { now in
                HStack(spacing: 18) {
                    // Dokunaçlar kalan süredir: soldan sağa kısalırlar.
                    MascotView(mood: mood(at: now), tint: prefs.accentColor, followsPointer: true)
                        .frame(width: 58, height: 98)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(timers.text(mode, at: now))
                            .font(.system(size: 42, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.Ink.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(caption).font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            options.frame(height: 28)
            controls.frame(height: 36).padding(.top, 10)
        }
    }

    private func mood(at now: Date) -> MascotMood {
        guard mode != .stopwatch else { return timers.isRunning(mode) ? .drifting : .calm }
        if mode == .focus, timers.phase != .work { return MascotMood(eyes: .closed, tentacles: .levels(Array(repeating: CGFloat(timers.fraction(mode, at: now)), count: 4))) }
        return timers.isIdle(mode) ? .calm : .focus(remaining: timers.fraction(mode, at: now))
    }

    private var caption: String {
        switch mode {
        case .focus:
            let set = "\(min(timers.round + (timers.phase == .work ? 1 : 0), TimerCenter.roundsPerSet))/\(TimerCenter.roundsPerSet)"
            let today = timers.focusesToday > 0 ? " · bugün \(timers.focusesToday)" : ""
            return "\(timers.phase.title) \(set)\(today)"
        case .countdown:
            guard let end = timers.countdown.end else { return timers.countdown.isPaused ? "Duraklatıldı" : "Süre seçin" }
            return "\(Format.time(end)) bitiş"
        case .stopwatch: return timers.isRunning(mode) ? "Sürüyor" : timers.isIdle(mode) ? "Hazır" : "Duraklatıldı"
        }
    }

    @ViewBuilder
    private var options: some View {
        switch mode {
        case .focus:
            HStack(spacing: 6) {
                lengthMenu("Odak", value: $timers.workMinutes, options: [15, 20, 25, 30, 45, 50, 60, 90])
                lengthMenu("Mola", value: $timers.breakMinutes, options: [3, 5, 10, 15, 20])
            }
        case .countdown:
            HStack(spacing: 4) {
                ForEach(TimerCenter.countdownPresets, id: \.self) { minutes in
                    Button { timers.setCountdown(minutes: minutes) } label: {
                        Text("\(minutes)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(timers.countdownMinutes == minutes ? Color.black : Theme.Ink.primary)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(Capsule().fill(timers.countdownMinutes == minutes ? Theme.Ink.primary : Theme.Surface.raised))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("\(minutes) dakika")
                }
            }
            .disabled(!timers.isIdle(.countdown))
            .opacity(timers.isIdle(.countdown) ? 1 : 0.35)
        case .stopwatch:
            Color.clear
        }
    }

    private func lengthMenu(_ title: String, value: Binding<Int>, options: [Int]) -> some View {
        Menu {
            Picker(title, selection: value) {
                ForEach(options, id: \.self) { Text("\($0) dk").tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text("\(title) \(value.wrappedValue) dk").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Ink.primary)
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(Theme.Surface.raised))
        .fixedSize()
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button { timers.toggle(mode) } label: {
                Text(timers.isRunning(mode) ? "Duraklat" : timers.isIdle(mode) ? "Başlat" : "Sürdür").frame(minWidth: 62)
            }
            .buttonStyle(.primaryCapsule)
            if mode != .stopwatch {
                IconButton(symbol: "goforward.plus", label: "5 dakika ekle", size: 13) { timers.extend(mode, minutes: 5) }
            }
            if mode == .focus, !timers.isIdle(.focus) || timers.phase != .work {
                IconButton(symbol: "forward.end.fill", label: timers.phase == .work ? "Molaya geç" : "Molayı geç") { timers.skipPhase() }
            }
            if !timers.isIdle(mode) || mode == .focus && timers.round > 0 {
                IconButton(symbol: "arrow.counterclockwise", label: "Sıfırla") {
                    mode == .focus ? timers.resetSet() : timers.reset(mode)
                }
            }
        }
    }
}

// MARK: - Ajanda

private struct AgendaPane: View {
    private enum Section: Hashable { case events, reminders, days }

    @EnvironmentObject private var calendar: CalendarManager
    @EnvironmentObject private var habits: HabitStore
    @ViewState private var section = Section.events

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChipPicker(options: [.events, .reminders, .days], selection: $section) { title($0) }
                .padding(.leading, -8)
            Group {
                switch section {
                case .events: EventsList()
                case .reminders: RemindersList()
                case .days: DaysList()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { calendar.refresh() }
    }

    private func title(_ section: Section) -> String {
        switch section {
        case .events: return "Takvim"
        case .reminders: return calendar.reminders.isEmpty ? "Anımsatıcılar" : "Anımsatıcılar \(calendar.reminders.count)"
        case .days: return habits.events.isEmpty ? "Günler" : "Günler \(habits.events.count)"
        }
    }
}

/// Dar sütunlarda boş/izin durumu: resimsiz, ne olduğu ve sonraki adım.
private struct Hint: View {
    let title: String
    var detail: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
            if let detail {
                Text(detail).font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.secondaryCapsule).padding(.top, 6)
            }
        }
        .padding(.top, 4)
    }
}

private struct EventsList: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var calendar: CalendarManager

    var body: some View {
        switch calendar.eventAccess {
        case .unknown:
            Hint(
                title: "Takviminiz burada görünsün",
                detail: "Toplantıya 10 dakika kala çentikte haber verir, bağlantısı varsa tek tıkla katılırsınız.",
                actionTitle: "Erişime izin ver"
            ) { calendar.requestAccessAndRefresh() }
        case .denied:
            Hint(title: "Takvim erişimi kapalı", detail: "Gizlilik ve Güvenlik ayarlarından açabilirsiniz.", actionTitle: "Sistem Ayarları'nı aç") {
                SystemSettingsPane.calendars.open()
            }
        case .granted:
            TimelineView(.everyMinute) { context in list(now: context.date) }
        }
    }

    @ViewBuilder
    private func list(now: Date) -> some View {
        let days = Agenda.days(calendar.events, now: now)
        let next = Agenda.next(calendar.events, now: now)
        if days.isEmpty {
            Hint(title: "Önümüzdeki \(Agenda.horizon) gün boş", detail: "Takvim uygulamasına eklediğiniz etkinlikler burada görünür.")
        } else {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: 6) {
                            SectionLabel(Format.day(day.date, now: now))
                            ForEach(day.events) { row($0, isNext: $0.id == next?.id, now: now) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
        }
    }

    private func row(_ event: AgendaEvent, isNext: Bool, now: Date) -> some View {
        HStack(spacing: 10) {
            Text(event.isAllDay ? "Tüm gün" : Format.time(event.start))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.Ink.secondary)
                .lineLimit(1)
                .frame(width: 48, alignment: .leading)
            Capsule().fill(event.color).frame(width: 3, height: 18)
            Text(event.title).font(isNext ? Theme.Text.bodyStrong : Theme.Text.body).foregroundStyle(Theme.Ink.primary).lineLimit(1)
            Spacer(minLength: 4)
            if isNext {
                Text(event.start <= now ? "sürüyor" : Format.until(event.start, now: now))
                    .font(Theme.Text.label).foregroundStyle(Theme.Ink.secondary)
            }
            if let url = event.joinURL {
                Button("Katıl") {
                    vm.collapseNow()
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(CapsuleButtonStyle(kind: isNext ? .primary : .secondary))
            }
        }
        .frame(minHeight: event.joinURL == nil ? 22 : 28)
        .accessibilityElement(children: .combine)
    }
}

private struct RemindersList: View {
    @EnvironmentObject private var calendar: CalendarManager

    var body: some View {
        switch calendar.reminderAccess {
        case .unknown:
            Hint(title: "Anımsatıcılarınız burada görünsün", detail: "Buradan tamamlayabilirsiniz.", actionTitle: "Erişime izin ver") {
                calendar.requestAccessAndRefresh()
            }
        case .denied:
            Hint(title: "Anımsatıcı erişimi kapalı", detail: "Gizlilik ve Güvenlik ayarlarından açabilirsiniz.", actionTitle: "Sistem Ayarları'nı aç") {
                SystemSettingsPane.reminders.open()
            }
        case .granted where calendar.reminders.isEmpty:
            Hint(title: "Bekleyen anımsatıcı yok")
        case .granted:
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(calendar.reminders) { reminder in
                        HStack(spacing: 6) {
                            IconButton(symbol: "circle", label: "“\(reminder.title)” tamamlandı", size: 13, target: 26) {
                                withAnimation(Motion.standard) { calendar.complete(reminder) }
                            }
                            Text(reminder.title).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary).lineLimit(1)
                            Spacer(minLength: 4)
                            if let due = reminder.due {
                                let late = Agenda.isOverdue(reminder, now: Date())
                                Text(dueText(due, hasTime: reminder.hasTime))
                                    .font(Theme.Text.label)
                                    .foregroundStyle(late ? Theme.attention : Theme.Ink.secondary)
                                    .accessibilityLabel(late ? "Gecikti, \(dueText(due, hasTime: reminder.hasTime))" : dueText(due, hasTime: reminder.hasTime))
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .padding(.leading, -6)
                .padding(.bottom, 8)
            }
        }
    }

    private func dueText(_ due: Date, hasTime: Bool) -> String {
        hasTime ? "\(Format.day(due)) \(Format.time(due))" : Format.day(due)
    }
}

private struct DaysList: View {
    @EnvironmentObject private var habits: HabitStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Ad", text: $habits.draftName, prompt: Text("Sınav, tatil, teslim…").foregroundColor(Theme.Ink.tertiary))
                    .textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.Ink.primary)
                    .padding(.horizontal, 10).frame(height: 28).well()
                    .onSubmit(habits.commitDraft)
                DatePicker("Tarih", selection: $habits.draftDate, in: Date()..., displayedComponents: .date)
                    .datePickerStyle(.compact).labelsHidden()
                IconButton(symbol: "plus", label: "Ekle", isOn: habits.canCommitDraft, action: habits.commitDraft)
                    .disabled(!habits.canCommitDraft)
            }
            if habits.events.isEmpty {
                Hint(title: "Beklediğiniz bir gün mü var?", detail: "Ekleyin, kaç gün kaldığı burada dursun.")
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(habits.sortedEvents) { event in
                            HStack(spacing: 8) {
                                Text(event.name).font(Theme.Text.body).lineLimit(1)
                                    .foregroundStyle(event.daysLeft < 0 ? Theme.Ink.tertiary : Theme.Ink.primary)
                                Spacer(minLength: 4)
                                Text(Format.daysLeft(event.daysLeft))
                                    .font(.system(size: 13, weight: (0...3).contains(event.daysLeft) ? .bold : .medium).monospacedDigit())
                                    .foregroundStyle(event.daysLeft < 0 ? Theme.Ink.tertiary : Theme.Ink.primary)
                                IconButton(symbol: "xmark", label: "“\(event.name)” gününü sil", size: 9, target: 24, ink: Theme.Ink.glyph) {
                                    withAnimation(Motion.standard) { habits.removeEvent(event) }
                                }
                            }
                            .transition(.opacity)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }
}

// MARK: - İsteğe bağlı kartlar

private struct ExtrasRow: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var habits: HabitStore
    @EnvironmentObject private var stats: SystemStats
    @EnvironmentObject private var network: NetworkMonitor

    var body: some View {
        HStack(spacing: 8) {
            if prefs.isCardEnabled(.water) {
                strip("drop.fill", "\(habits.waterCount)/\(habits.waterGoal) bardak") {
                    IconButton(symbol: "minus", label: "Bir bardak çıkar", size: 10, target: 26) { habits.undoWater() }
                    IconButton(symbol: "plus", label: "Bir bardak ekle", size: 10, target: 26) { habits.drinkWater() }
                }
                .onAppear { habits.rolloverIfNeeded() }
                .contextMenu {
                    Picker("Günlük hedef", selection: $habits.waterGoal) {
                        ForEach([4, 6, 8, 10, 12], id: \.self) { Text("\($0) bardak").tag($0) }
                    }
                }
            }
            if prefs.isCardEnabled(.counter) {
                strip("number", "\(habits.counterValue)") {
                    IconButton(symbol: "minus", label: "Sayacı azalt", size: 10, target: 26) { habits.counterValue -= 1 }
                    IconButton(symbol: "plus", label: "Sayacı artır", size: 10, target: 26) { habits.counterValue += 1 }
                }
                .contextMenu { Button("Sıfırla") { habits.counterValue = 0 } }
            }
            if prefs.isCardEnabled(.system) {
                strip("cpu", String(format: "%%%.0f · %.1f GB", locale: Format.locale, stats.cpuUsage * 100, stats.memoryUsedGB)) {
                    Text("↓ \(NetworkMonitor.format(network.downloadBps))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.Ink.secondary)
                        .lineLimit(1).fixedSize()
                        .padding(.trailing, 8)
                }
                .help("İşlemci, bellek ve indirme hızı")
                .onAppear { setSampling(true) }
                .onDisappear { setSampling(false) }
            }
        }
    }

    private func setSampling(_ active: Bool) {
        stats.setActive(active)
        network.setActive(active)
    }

    private func strip(_ symbol: String, _ text: String, @ViewBuilder controls: () -> some View) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Ink.tertiary)
            Text(text).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.Ink.primary).lineLimit(1)
            Spacer(minLength: 0)
            controls()
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.Surface.well))
    }
}
