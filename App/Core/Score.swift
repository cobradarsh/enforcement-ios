import Foundation

/// How well what was planned was also done: the times a move came up, against the times it was answered with yes.
struct Score: Equatable {
    var done = 0
    var missed = 0

    /// nil until there is something to score.
    var percent: Int? { done + missed == 0 ? nil : Int((Double(done) / Double(done + missed) * 100).rounded()) }

    static func + (a: Score, b: Score) -> Score { Score(done: a.done + b.done, missed: a.missed + b.missed) }

    static let day: TimeInterval = 86_400

    /// The times a reminder has come up until now, newest first (the last 60 at most).
    static func times(_ r: Reminder, until now: Date, calendar: Calendar = .current) -> [Date] {
        guard r.at <= now else { return [] }
        guard r.repeats != "once" else { return [r.at] }
        let step = r.repeats == "weekly" ? 7 : 1
        var out: [Date] = []
        let days = Int(now.timeIntervalSince(r.at) / day)
        var k = days / step + 1
        while k >= 0, out.count < 60 {
            if let d = calendar.date(byAdding: .day, value: k * step, to: r.at), d <= now { out.append(d) }
            k -= 1
        }
        return out
    }

    /// The next time it comes up.
    static func next(_ r: Reminder, after now: Date, calendar: Calendar = .current) -> Date? {
        if r.at > now { return r.at }
        guard r.repeats != "once", r.on else { return nil }
        let step = r.repeats == "weekly" ? 7 : 1
        var k = Int(now.timeIntervalSince(r.at) / day) / step
        for _ in 0..<4 {
            if let d = calendar.date(byAdding: .day, value: k * step, to: r.at), d > now { return d }
            k += 1
        }
        return nil
    }

    /// The occurrence that still waits for "Did you do it?": it has come up and has no answer since.
    static func open(_ r: Reminder, now: Date, calendar: Calendar = .current) -> Date? {
        guard r.on || r.repeats == "once", let last = times(r, until: now, calendar: calendar).first else { return nil }
        if r.checks.contains(where: { $0.at >= last }) { return nil }
        return now.timeIntervalSince(last) <= (r.repeats == "daily" ? day : 3 * day) ? last : nil
    }

    static func of(_ r: Reminder, now: Date = Date(), calendar: Calendar = .current) -> Score {
        var s = Score()
        let times = times(r, until: now, calendar: calendar)
        // A yes counts for the time it belongs to; skipped times count neither way.
        for (i, t) in times.enumerated() {
            let end = i == 0 ? Date.distantFuture : times[i - 1]
            let answers = r.checks.filter { $0.at >= t && $0.at < end }
            if answers.contains(where: { $0.answer == .yes }) {
                s.done += 1
            } else if answers.contains(where: { $0.answer == .no }) {
                s.missed += 1
            } else if answers.isEmpty, i > 0 || now.timeIntervalSince(t) > day {
                // No answer within a day, or until it came up again.
                if r.on || r.repeats == "once" { s.missed += 1 }
            }
        }
        // Done before it was due.
        if times.isEmpty, r.checks.contains(where: { $0.answer == .yes }) { s.done += 1 }
        return s
    }

    static func of(_ all: [Reminder], now: Date = Date()) -> Score { all.reduce(Score()) { $0 + of($1, now: now) } }
}
