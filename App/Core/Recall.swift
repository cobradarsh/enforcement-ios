import Foundation

/// Buzan's rhythm of reviews: after 10 minutes, a day, a week, a month and six months.
enum Recall {
    /// What a test changes: with four in five recalled the next review moves further away, else the same one comes again.
    static func passed(_ r: Retention, right: Int, of: Int, now: Date = Date()) -> Retention {
        var out = r
        out.results.append(.init(at: now, right: right, of: of))
        let good = of > 0 && right * 5 >= of * 4
        // Practising before a review is due is welcome, but it does not count as that review.
        let early = r.due.map { $0.timeIntervalSince(now) > 0.1 * Retention.rhythm[min(r.stage, Retention.rhythm.count - 1)] } ?? false
        if good, early { return out }
        if good, !r.results.isEmpty { out.stage = min(r.stage + 1, Retention.rhythm.count) }
        if out.stage >= Retention.rhythm.count {
            out.due = nil
        } else {
            out.due = now.addingTimeInterval(good ? Retention.rhythm[out.stage] : min(Retention.rhythm[out.stage], 86_400))
        }
        return out
    }
}
