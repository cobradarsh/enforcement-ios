import SwiftUI

enum ReminderText {
    /// "today 5:00 PM", "Fri 2 Jan, 5:00 PM", "every day 9:00 AM"
    static func when(_ r: Reminder, now: Date = Date()) -> String {
        switch r.repeats {
        case "daily": return "every day \(Clock.time(r.at))"
        case "weekly": return "every \(Clock.format(r.at, "EEEE")) \(Clock.time(r.at))"
        default:
            let c = Calendar.current
            if c.isDateInToday(r.at) { return "today \(Clock.time(r.at))" }
            if c.isDateInTomorrow(r.at) { return "tomorrow \(Clock.time(r.at))" }
            return Clock.format(r.at, "EEE d MMM, h:mm a")
        }
    }
}

/// "Enforce it": what is due, "Did you do it?", and the score.
struct EnforceView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @State private var now = Date()
    @State private var allowed = true
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let open = library.reminders.compactMap { r in Score.open(r, now: now).map { (r, $0) } }.sorted { $0.1 < $1.1 }
        let coming = library.reminders.compactMap { r in r.on ? Score.next(r, after: now).map { (r, $0) } : nil }.sorted { $0.1 < $1.1 }
        let recalls = library.books.filter { b in library.notes(b.id).retention.map { ($0.due ?? .distantFuture) <= now } ?? false }
        let score = Score.of(library.reminders, now: now)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TabHeading(title: "Enforce", line: "Knowing is not doing. This is where you are asked.").id("top")
                    if library.reminders.isEmpty, recalls.isEmpty {
                        EmptyState(glyph: .enforce, title: "Nothing to enforce yet",
                                   text: "Open a plan and tap Enforce it. Every move gets a time, you get reminded, and afterwards you are asked whether you did it.",
                                   button: library.situations.contains(where: { !$0.rounds.isEmpty }) ? "Open the last plan" : nil) {
                            if let s = library.situations.first(where: { !$0.rounds.isEmpty }) { router.show(.situation(s.id)) }
                        }
                    } else {
                        if let p = score.percent {
                            HStack(spacing: 20) {
                                ScoreRing(value: Double(p) / 100, size: 104, label: "done")
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(p >= 80 ? "You do what you plan" : p >= 50 ? "More than half gets done" : "Most of it stays on paper").font(Fonts.heading(19)).foregroundStyle(t.title)
                                    Text("\(score.done) done, \(score.missed) missed. A move counts as missed when a day passes without a yes.").font(Fonts.body(14)).foregroundStyle(t.soft)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .card(padding: 18)
                        }
                        if !allowed {
                            Button {
                                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                            } label: {
                                HStack(spacing: 12) {
                                    GlyphView(.bell, size: 28, tint: t.warn)
                                    Text("Notifications are off, so nothing can remind you. Tap to open Settings.").font(Fonts.body(15)).foregroundStyle(t.text).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .card(padding: 14, tint: t.warn)
                            }
                            .buttonStyle(RowButton())
                        }
                        ForEach(recalls) { b in
                            HStack(spacing: 14) {
                                HeroGlyph(.brain, size: 56)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Can you still see the pictures?").font(Fonts.heading(17)).foregroundStyle(t.title)
                                    Text(b.title).font(Fonts.body(14)).foregroundStyle(t.soft).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Button("Test me") { router.cover = .test(b.id) }.buttonStyle(QuietButton())
                            }
                            .card(padding: 14, tint: t.accent)
                        }
                        if !open.isEmpty {
                            SectionTitle("Did you do it?", glyph: .outcome).id("open")
                            ForEach(open, id: \.0.id) { r, at in question(r, at) }
                        }
                        if !coming.isEmpty {
                            SectionTitle("Coming up", glyph: .bell).id("coming")
                            ForEach(coming, id: \.0.id) { r, _ in row(r) }
                        }
                        let past = library.reminders.filter { !$0.checks.isEmpty }
                        if !past.isEmpty {
                            SectionTitle("How it went", glyph: .steps).id("past")
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(past) { r in history(r) }
                            }
                            .card()
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .modifier(Scrolls(proxy: proxy))
        }
        .screen()
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(clock) { now = $0 }
        .task(id: library.reminders.count) {
            now = Date()
            if !library.demo, !library.reminders.isEmpty { allowed = await Reminders.allowed() }
        }
    }

    private func question(_ r: Reminder, _ at: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(r.question.isEmpty ? r.title : r.question).font(Fonts.heading(18)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
                Text("\(r.title) · \(Clock.format(at, "EEE d MMM, h:mm a"))").font(Fonts.label(13)).foregroundStyle(t.soft)
            }
            HStack(spacing: 10) {
                Button("Yes, done") {
                    Haptic.success()
                    library.answer(r.id, .yes)
                }
                .buttonStyle(MainButton())
                Button("No") {
                    Haptic.warn()
                    library.answer(r.id, .no)
                }
                .buttonStyle(QuietButton())
                Button("Didn't apply") { library.answer(r.id, .skip) }.buttonStyle(QuietButton())
            }
        }
        .card(tint: t.accent)
    }

    private func row(_ r: Reminder) -> some View {
        Button { router.sheet = .remind(situation: r.situation, move: r.move) } label: {
            HStack(alignment: .top, spacing: 12) {
                GlyphView(r.repeats == "once" ? .bell : .moment, size: 26)
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.title).font(Fonts.strong(16)).foregroundStyle(t.text)
                    Text(ReminderText.when(r, now: now).capitalizedFirst).font(Fonts.label(13)).foregroundStyle(t.accent)
                    Text(r.text).font(Fonts.body(14)).foregroundStyle(t.soft).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(t.soft)
            }
            .card(padding: 14)
        }
        .buttonStyle(RowButton())
    }

    private func history(_ r: Reminder) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(r.title).font(Fonts.body(15)).foregroundStyle(t.text).lineLimit(2)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(Array(r.checks.suffix(7).enumerated()), id: \.offset) { _, c in
                    Image(systemName: c.answer == .yes ? "checkmark.circle.fill" : c.answer == .no ? "xmark.circle" : "minus.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(c.answer == .yes ? t.good : t.soft)
                }
            }
        }
    }
}

/// Gives every move of a plan its time at once.
struct EnforceSheet: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var router: Router
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var at = Date().addingTimeInterval(86_400)
    @State private var chosen: Set<String> = []
    @State private var ready = false

    var body: some View {
        let s = library.situation(id)
        let moves = s?.rounds.last?.plan.moves ?? []
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Enforce it").font(Fonts.title(26)).foregroundStyle(t.title)
                    Text("You are reminded when a move is due and asked an hour later whether you did it.").font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                    DatePicker("It happens on", selection: $at).font(Fonts.strong(16)).foregroundStyle(t.text).card(padding: 14)
                    ForEach(moves) { m in
                        Button {
                            Haptic.tap()
                            if chosen.contains(m.id) { chosen.remove(m.id) } else { chosen.insert(m.id) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: chosen.contains(m.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(chosen.contains(m.id) ? t.accent : t.soft)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(m.name).font(Fonts.strong(16)).foregroundStyle(t.text)
                                    Text(time(m)).font(Fonts.label(13)).foregroundStyle(t.accent)
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .card(padding: 14)
                        }
                        .buttonStyle(RowButton())
                    }
                    Text("Each time can be changed on the move itself.").font(Fonts.label(13)).foregroundStyle(t.soft)
                }
                .padding(18)
            }
            .screen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(chosen.isEmpty ? "Choose what to enforce" : "Enforce \(chosen.count) \(chosen.count == 1 ? "move" : "moves")") { save(moves) }
                    .buttonStyle(MainButton()).disabled(chosen.isEmpty)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(t.bg.opacity(0.94).ignoresSafeArea())
            }
        }
        .onAppear {
            guard !ready else { return }
            ready = true
            if let d = s?.at { at = d }
            chosen = Set(moves.map { $0.id })
        }
    }

    private func date(_ m: Move) -> Date { Times.of(m, event: at) }

    private func time(_ m: Move) -> String {
        let d = date(m)
        let r = Reminder(book: "", situation: "", move: "", title: "", text: "", question: "", at: d, repeats: m.repeats)
        return ReminderText.when(r).capitalizedFirst
    }

    private func save(_ moves: [Move]) {
        guard let s = library.situation(id) else { return }
        if s.at == nil { library.updateSituation(id) { $0.at = at } }
        for m in moves where chosen.contains(m.id) { library.set(Times.reminder(m, s, at: date(m), old: library.reminders.first { $0.move == m.id })) }
        Task {
            if await Reminders.allow() == false, !library.demo { library.say("Allow notifications for Enforcement in Settings, or nothing can remind you.") }
        }
        dismiss()
        library.say("\(chosen.count) \(chosen.count == 1 ? "move" : "moves") enforced")
    }
}

/// When a move is due.
enum Times {
    static func of(_ m: Move, event: Date, now: Date = Date()) -> Date {
        if m.repeats != "once" {
            // Practice: at a fixed hour, starting with the next one that comes.
            let c = Calendar.current
            let hour = c.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? now
            return hour > now ? hour : c.date(byAdding: .day, value: 1, to: hour) ?? hour
        }
        let usual = m.phase == "before" ? -120 : m.phase == "after" ? 120 : 0
        let d = event.addingTimeInterval(Double(m.offset ?? usual) * 60)
        // What should have happened already is due at once.
        return d > now ? d : (event > now && m.phase == "before" ? now.addingTimeInterval(600) : d)
    }

    static func reminder(_ m: Move, _ s: Situation, at: Date, old: Reminder?) -> Reminder {
        var r = old ?? Reminder(book: s.book, situation: s.id, move: m.id, title: m.name, text: "", question: m.question, at: at)
        r.title = m.name
        r.text = m.say.first.map { "Say: “\($0)”" } ?? m.steps.first ?? m.moment
        r.question = m.question
        r.at = at
        r.repeats = m.repeats
        r.on = true
        return r
    }
}

/// The time of one move.
struct RemindSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    let situation: String
    let move: String
    @State private var at: Date
    @State private var repeats: String

    init(situation: String, move: String) {
        self.situation = situation
        self.move = move
        let l = Library.shared
        let s = l.situation(situation)
        let m = s?.rounds.reversed().lazy.compactMap { $0.plan.moves.first { $0.id == move } }.first
        if let r = l.reminders.first(where: { $0.move == move }) {
            _at = State(initialValue: r.at)
            _repeats = State(initialValue: r.repeats)
        } else {
            let event = s?.at ?? Date().addingTimeInterval(3_600)
            _at = State(initialValue: m.map { Times.of($0, event: event) } ?? event)
            _repeats = State(initialValue: m?.repeats ?? "once")
        }
    }

    private var found: Move? { library.situation(situation)?.rounds.reversed().lazy.compactMap { $0.plan.moves.first { $0.id == move } }.first }

    var body: some View {
        let old = library.reminders.first { $0.move == move }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(found?.name ?? "Reminder").font(Fonts.title(24)).foregroundStyle(t.title).fixedSize(horizontal: false, vertical: true)
                if let m = found, !m.moment.isEmpty { Point(.moment, "The moment", m.moment) }
                DatePicker(repeats == "once" ? "Remind me" : "Starting", selection: $at).font(Fonts.strong(16)).foregroundStyle(t.text).card(padding: 14)
                HStack(spacing: 8) {
                    ForEach([("once", "Once"), ("daily", "Every day"), ("weekly", "Every week")], id: \.0) { id, name in
                        Chip(text: name, on: repeats == id) { repeats = id }
                    }
                }
                Button(old?.on == true ? "Change" : "Remind me") {
                    guard let m = found, let s = library.situation(situation) else { return }
                    var r = Times.reminder(m, s, at: at, old: old)
                    r.repeats = repeats
                    library.set(r)
                    Task {
                        if await Reminders.allow() == false, !library.demo { library.say("Allow notifications for Enforcement in Settings, or nothing can remind you.") }
                    }
                    dismiss()
                }
                .buttonStyle(MainButton())
                if let o = old {
                    Button("Remove this reminder", role: .destructive) {
                        library.remove(reminder: o.id)
                        dismiss()
                    }
                    .font(Fonts.strong(15)).foregroundStyle(t.bad).frame(maxWidth: .infinity)
                }
            }
            .padding(20)
        }
        .screen()
        .presentationDetents([.medium, .large])
    }
}
