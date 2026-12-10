import Foundation
import UserNotifications

@main
struct DeadlineChecks {
    @MainActor
    static func main() throws {
        let calendar = plannerCalendar
        let now = date("2026-03-28 08:00")
        let due = date("2026-03-29 12:00")
        let work = date("2026-03-28 15:00")
        let followUp = date("2026-03-29 10:00")
        let dueReminder = TaskReminder(schedule: .beforeDeadline(minutes: 0))
        let dayBefore = TaskReminder(schedule: .beforeDeadline(minutes: 1440))
        let custom = TaskReminder(schedule: .at(work))
        let entry = Entry(title: "Unterlagen senden", due: due, timed: true,
                          workBlock: TaskWorkBlock(start: work, durationMinutes: 45),
                          taskReminders: [dueReminder, dayBefore, custom],
                          followUp: TaskFollowUp(kind: .waitingForReply, date: followUp))

        let encoded = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(Entry.self, from: encoded)
        precondition(decoded == entry)
        var oldFields = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        for field in ["workBlock", "taskReminders", "followUp"] { oldFields.removeValue(forKey: field) }
        let oldPlan = try JSONSerialization.data(withJSONObject: oldFields)
        let legacy = try JSONDecoder().decode(Entry.self, from: oldPlan)
        precondition(legacy.due == due && legacy.workBlock == nil && legacy.taskReminders == nil && legacy.followUp == nil)

        var dayOnly = legacy
        dayOnly.due = calendar.startOfDay(for: due)
        dayOnly.timed = false
        precondition(dayOnly.taskReminderDate(dueReminder) == date("2026-03-29 09:00"))
        precondition(dayOnly.taskReminderDate(dayBefore) == date("2026-03-28 09:00"))
        precondition(entry.taskReminderDate(dayBefore) == date("2026-03-28 12:00"))

        let interval = DateInterval(start: now, end: date("2026-03-30 00:00"))
        let block = CalendarEngine.occurrences(of: entry, in: interval, calendar: calendar).first
        precondition(block?.start == work && block?.end == date("2026-03-28 15:45"))
        precondition(block?.isTimed == true && block?.isWorkBlock == true && block?.entry.due == due)
        let deadline = CalendarEngine.occurrences(of: entry, in: interval, calendar: calendar).last
        precondition(deadline?.id != block?.id && deadline?.entry.id == entry.id)
        precondition(deadline?.start == due && deadline?.end == due && deadline?.isWorkBlock == false)
        let secondDay = calendar.dateInterval(of: .day, for: due)!
        precondition(CalendarEngine.occurrences(of: entry, in: secondDay, calendar: calendar).count == 1)
        dayOnly.workBlock = entry.workBlock
        precondition(CalendarEngine.occurrences(of: dayOnly, in: interval, calendar: calendar).last?.isTimed == false)
        let legacyOccurrence = CalendarEngine.occurrences(of: legacy, in: interval, calendar: calendar).first
        precondition(legacyOccurrence?.start == due && legacyOccurrence?.end == due && legacyOccurrence?.isWorkBlock == false)
        var workOnly = entry
        workOnly.due = nil
        workOnly.event = CalendarEventData(status: .declined)
        let calendarItems = CalendarEngine.occurrences(in: interval, entries: [workOnly], layers: CalendarLayer.defaults,
                                                       preferences: CalendarPreferences())
        precondition(calendarItems.contains { $0.entry.id == workOnly.id && $0.isWorkBlock })
        for offset in 0..<7 {
            let demo = Demo.workspace(now: calendar.date(byAdding: .day, value: offset, to: now)!)
            let sample = demo.suggestions[0].entry
            precondition(sample.origin?.evidence.contains(displayDate(sample.due!, "EEEE")) == true)
        }

        var completed = entry
        completed.id = UUID()
        completed.completed = now
        let farDate = date("2026-06-02 12:00")
        let farAppointment = Entry(title: "Termin im Juni", kind: .appointment, due: farDate, timed: true,
                                   event: CalendarEventData(reminderMinutes: 60))
        let series = Entry(title: "Serie", kind: .appointment, due: date("2026-05-17 12:00"), timed: true,
                           recurrence: .weekly, event: CalendarEventData(reminderMinutes: 10080))
        let plan = CalendarNotificationPlan.make(
            entries: [entry, completed, farAppointment, series], calendar: calendar, now: now
        )
        precondition(plan.filter { $0.identifier.hasPrefix("takt.task.") }.map(\.date) ==
                     [date("2026-03-28 12:00"), work, followUp, due])
        precondition(plan.first { $0.date == followUp }?.body == "Warte auf Antwort")
        precondition(!plan.contains { $0.identifier.contains(completed.id.uuidString) })
        precondition(plan.contains { $0.date == date("2026-06-02 11:00") && $0.title == "Termin im Juni" })
        precondition(plan.contains { $0.date == date("2026-05-10 12:00") && $0.title == "Serie" })
        let afterDue = CalendarNotificationPlan.make(entries: [entry], calendar: calendar,
                                                      now: due.addingTimeInterval(-15))
        precondition(afterDue.map(\.date) == [due])
        let disabled = CalendarNotificationPlan.reconcile(desired: [], pending: ["takt.event.alt": [], "takt.task.alt": []])
        precondition(disabled.removed == ["takt.event.alt", "takt.task.alt"] && disabled.updates.isEmpty)
        let desired = Array(plan.prefix(3))
        let delta = CalendarNotificationPlan.reconcile(
            desired: desired, pending: [desired[0].identifier: desired[0].signature,
                                        desired[1].identifier: ["alte Fassung"], "takt.event.alt": [],
                                        "andere-mitteilung": []]
        )
        precondition(delta.removed == ["takt.event.alt"] && delta.updates == Array(desired.dropFirst()))
        let nextMinute = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.up) + 60)
        let request = CalendarAlerts.request(for: PlannedNotification(identifier: "takt.task.test",
                                                                      date: nextMinute, title: "Test", body: "Frist"))
        let trigger = request.trigger as? UNCalendarNotificationTrigger
        precondition(request.identifier == "takt.task.test" && trigger?.nextTriggerDate() == nextMinute)

        precondition(ProcessInfo.processInfo.environment["TAKT_TEST_DIRECTORY"] != nil)
        let store = PlannerStore()
        store.leaveDemo()
        let brief = Entry(title: "Kurze Aufgabe", duration: 10)
        precondition(store.save(brief))
        precondition(store.scheduleTask(brief.id, at: work))
        precondition(store.entries.first { $0.id == brief.id }?.workBlock?.durationMinutes == 10)
        store.remove(brief)

        var recurring = entry
        recurring.recurrence = .weekly
        recurring.due = calendar.date(byAdding: .day, value: 1, to: .now)
        precondition(store.save(recurring))
        precondition(store.scheduleTask(recurring.id, at: work.addingTimeInterval(3600)))
        let scheduled = store.entries.first { $0.id == recurring.id }
        precondition(scheduled?.workBlock == TaskWorkBlock(start: work.addingTimeInterval(3600), durationMinutes: 45))
        precondition(scheduled?.due == recurring.due)
        store.complete(recurring)
        precondition(store.entries.first { $0.id == recurring.id }?.completed != nil)
        precondition(!store.scheduleTask(recurring.id, at: work))
        let next = store.entries.first { $0.id != recurring.id }
        precondition(next?.due == calendar.date(byAdding: .weekOfYear, value: 1, to: recurring.due!))
        precondition(next?.workBlock == nil && next?.followUp == nil && next?.taskReminders == [dueReminder, dayBefore])
        print("Frist, Arbeitszeit, Wiedervorlage und Benachrichtigungsabgleich geprüft.")
    }

    private static func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = berlin
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }
}
