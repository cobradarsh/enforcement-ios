import Foundation
import UIKit
import UserNotifications

/// The app's notifications: a move when its time has come, "Did you do it?" afterwards, recall sessions, and word when
/// a long reading is finished. All of them are made on the phone.
@MainActor
enum Reminders {
    private nonisolated static let center = UNUserNotificationCenter.current()
    static let moveCategory = "en.move"
    static let recallCategory = "en.recall"

    static func setup() {
        let yes = UNNotificationAction(identifier: "yes", title: "Done")
        let no = UNNotificationAction(identifier: "no", title: "Didn't do it")
        let later = UNNotificationAction(identifier: "later", title: "Remind me in an hour")
        let test = UNNotificationAction(identifier: "test", title: "Test me", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: moveCategory, actions: [yes, no, later], intentIdentifiers: []),
            UNNotificationCategory(identifier: recallCategory, actions: [test], intentIdentifiers: []),
        ])
    }

    /// Asks once; afterwards the answer stands.
    @discardableResult
    static func allow() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false }

    static func allowed() async -> Bool {
        let s = await center.notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    /// Plans everything anew from what is stored. iOS keeps 64 at most, so the nearest come first.
    static func refresh(_ library: Library) {
        guard !library.demo else { return }
        let now = Date()
        var plan: [(Date, UNNotificationRequest)] = []
        let calendar = Calendar.current
        for r in library.reminders where r.on {
            guard let next = Score.next(r, after: now) else {
                if let open = Score.open(r, now: now) { plan += question(r, at: open.addingTimeInterval(3600), now: now) }
                continue
            }
            let c = UNMutableNotificationContent()
            c.title = r.title
            c.body = r.text
            c.sound = .default
            c.categoryIdentifier = moveCategory
            c.threadIdentifier = r.situation
            c.userInfo = ["reminder": r.id, "situation": r.situation]
            c.interruptionLevel = .active
            let trigger: UNCalendarNotificationTrigger
            switch r.repeats {
            case "daily": trigger = .init(dateMatching: calendar.dateComponents([.hour, .minute], from: r.at), repeats: true)
            case "weekly": trigger = .init(dateMatching: calendar.dateComponents([.weekday, .hour, .minute], from: r.at), repeats: true)
            default: trigger = .init(dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: next), repeats: false)
            }
            plan.append((next, UNNotificationRequest(identifier: "move." + r.id, content: c, trigger: trigger)))
            // And an hour later the question, for the next times it comes up.
            var at = next
            for _ in 0..<(r.repeats == "once" ? 1 : 3) {
                plan += question(r, at: at.addingTimeInterval(3600), now: now)
                at = calendar.date(byAdding: .day, value: r.repeats == "weekly" ? 7 : 1, to: at) ?? at
            }
        }
        for b in library.books {
            guard let due = library.notes(b.id).retention?.due, due > now else { continue }
            let c = UNMutableNotificationContent()
            c.title = "Can you still see the pictures?"
            c.body = "Time to recall \(b.title). It takes two minutes."
            c.sound = .default
            c.categoryIdentifier = recallCategory
            c.userInfo = ["recall": b.id]
            let t = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: due), repeats: false)
            plan.append((due, UNNotificationRequest(identifier: "recall." + b.id, content: c, trigger: t)))
        }
        let chosen = plan.sorted { $0.0 < $1.0 }.prefix(60).map { $0.1 }
        center.getPendingNotificationRequests { old in
            let keep = Set(chosen.map { $0.identifier })
            let gone = old.map { $0.identifier }.filter { !keep.contains($0) && !$0.hasPrefix("later.") }
            center.removePendingNotificationRequests(withIdentifiers: gone)
            for r in chosen { center.add(r) }
        }
    }

    private static func question(_ r: Reminder, at: Date, now: Date) -> [(Date, UNNotificationRequest)] {
        guard at > now else { return [] }
        let c = UNMutableNotificationContent()
        c.title = "Did you do it?"
        c.body = r.question.isEmpty ? r.title : r.question
        c.sound = .default
        c.categoryIdentifier = moveCategory
        c.threadIdentifier = r.situation
        c.userInfo = ["reminder": r.id, "situation": r.situation]
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        let t = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return [(at, UNNotificationRequest(identifier: "ask.\(r.id).\(Int(at.timeIntervalSince1970 / 60))", content: c, trigger: t))]
    }

    /// Says something at once, but only when the app is not in front.
    static func tell(_ title: String, _ text: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = text
        c.sound = .default
        center.add(UNNotificationRequest(identifier: "now." + UUID().uuidString, content: c, trigger: nil))
    }

    /// A notification was answered or opened.
    static func answered(_ action: String, _ info: [AnyHashable: Any]) {
        let library = Library.shared
        if let book = info["recall"] as? String {
            Router.shared.recall(book)
            return
        }
        guard let id = info["reminder"] as? String, let r = library.reminders.first(where: { $0.id == id }) else { return }
        switch action {
        case "yes": library.answer(id, .yes)
        case "no": library.answer(id, .no)
        case "later":
            let c = UNMutableNotificationContent()
            c.title = r.title
            c.body = r.text
            c.sound = .default
            c.categoryIdentifier = moveCategory
            c.userInfo = info
            center.add(UNNotificationRequest(identifier: "later." + r.id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)))
        default: Router.shared.tab = .enforce
        }
    }

    static func clearBadge() {
        center.removeAllDeliveredNotifications()
        UIApplication.shared.applicationIconBadgeNumber = 0
    }
}
