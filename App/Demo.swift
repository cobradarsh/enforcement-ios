import SwiftUI
import UIKit

/// An invented library for the test hooks and the simulator pictures: made-up books, a made-up situation, nothing of
/// the owner's. It lives in a folder of its own.
enum Demo {
    static let quiet = "demo-quiet", hinges = "demo-hinges", scan = "demo-scan"

    @MainActor
    static func write(to root: URL, empty: Bool) {
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root.appendingPathComponent("books"), withIntermediateDirectories: true)
        guard !empty else { return }
        let pages = quietPages()
        save(book(quiet, "The Quiet Table", "Mara Ellison", .epub, pages, chapters: chapters, days: 2), pages, notes(), root, color: "#1F3A34", mark: "#E8C27A")
        let other = Array(pages.prefix(9)).map { BookPage(text: $0.text, label: nil, section: 0) }
        save(book(hinges, "Small Hinges", "T. R. Okafor", .pdf, other, chapters: ["How doors move"], days: 6), other, nil, root, color: "#5A2E2A", mark: "#F1D9C0")
        save(book(scan, "Notes on Patience", "Library scan", .pdf, other, chapters: ["Notes"], days: 20, ocr: 9), other, nil, root, color: "#28324A", mark: "#C9D4EA")
        let e = encoder()
        let s = situations()
        try? e.encode(s).write(to: root.appendingPathComponent("situations.json"))
        try? e.encode(reminders(s[0])).write(to: root.appendingPathComponent("reminders.json"))
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }

    private static func book(_ id: String, _ title: String, _ author: String, _ format: BookFormat, _ pages: [BookPage], chapters: [String], days: Double, ocr: Int = 0) -> Book {
        var b = Book(id: id, title: title, author: author, format: format, file: "original.bin")
        b.added = Date().addingTimeInterval(-days * 86_400)
        b.pages = pages.count
        b.words = pages.reduce(0) { $0 + $1.text.split(separator: " ").count }
        b.tokens = b.words * 14 / 10
        b.sections = chapters.enumerated().map { i, t in BookSection(title: t, first: (pages.firstIndex { $0.section == i } ?? 0) + 1) }
        b.countedPages = format == .epub
        b.ocrPages = ocr
        b.cover = true
        b.lastPage = 7
        b.ready = true
        return b
    }

    @MainActor
    private static func save(_ b: Book, _ pages: [BookPage], _ notes: BookNotes?, _ root: URL, color: String, mark: String) {
        let f = root.appendingPathComponent("books/" + b.id)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        let e = encoder()
        try? e.encode(b).write(to: f.appendingPathComponent("book.json"))
        try? e.encode(pages).write(to: f.appendingPathComponent("pages.json"))
        if let notes { try? e.encode(notes).write(to: f.appendingPathComponent("notes.json")) }
        try? Data(pages.map { $0.text }.joined(separator: "\n\n").utf8).write(to: f.appendingPathComponent(b.file))
        try? cover(b.title, b.author ?? "", color, mark).jpegData(compressionQuality: 0.9)?.write(to: f.appendingPathComponent("cover.jpg"))
    }

    private static func cover(_ title: String, _ author: String, _ color: String, _ mark: String) -> UIImage {
        let size = CGSize(width: 720, height: 1_080)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            UIColor(hex: color).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            UIColor(hex: mark).setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 210, y: 560, width: 300, height: 300))
            ring.lineWidth = 14
            ring.stroke()
            let line = UIBezierPath()
            line.move(to: CGPoint(x: 120, y: 710))
            line.addLine(to: CGPoint(x: 600, y: 710))
            line.lineWidth = 14
            line.stroke()
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            let ink = UIColor(hex: mark)
            let big = UIFont(name: "Georgia-Bold", size: 92) ?? .boldSystemFont(ofSize: 92)
            let small = UIFont(name: "Georgia", size: 40) ?? .systemFont(ofSize: 40)
            (title as NSString).draw(in: CGRect(x: 60, y: 130, width: 600, height: 380), withAttributes: [.font: big, .foregroundColor: ink, .paragraphStyle: p])
            (author as NSString).draw(in: CGRect(x: 60, y: 950, width: 600, height: 60), withAttributes: [.font: small, .foregroundColor: ink, .paragraphStyle: p])
        }
    }

    /// A photographed page for the text recognition check: dark type on warm paper, a little askew.
    @MainActor
    static func photographedPage(_ n: Int) -> UIImage? {
        let text = quietPages()[safe: n + 1]?.text ?? ""
        let size = CGSize(width: 1_500, height: 2_100)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            UIColor(hex: "#CFC6B4").setFill()
            c.fill(CGRect(origin: .zero, size: size))
            c.cgContext.rotate(by: 0.012)
            UIColor(hex: "#F4EEDF").setFill()
            c.fill(CGRect(x: 70, y: 40, width: 1_360, height: 1_980))
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 14
            p.paragraphSpacing = 26
            let font = UIFont(name: "Georgia", size: 42) ?? .systemFont(ofSize: 42)
            (text.replacingOccurrences(of: "# ", with: "") as NSString).draw(in: CGRect(x: 170, y: 150, width: 1_150, height: 1_740), withAttributes: [.font: font, .foregroundColor: UIColor(hex: "#2B2622"), .paragraphStyle: p])
            ("\(n + 12)" as NSString).draw(at: CGPoint(x: 730, y: 1_930), withAttributes: [.font: font, .foregroundColor: UIColor(hex: "#2B2622")])
        }
    }

    // MARK: The invented book

    static let chapters = ["The Pause", "Asking Before Telling", "The Fair Number", "Leaving a Door Open"]

    /// The sentences the invented analysis quotes stand in these pages word for word.
    static func quietPages() -> [BookPage] {
        let body: [[String]] = [
            ["Most people lose a negotiation in the two seconds after a number is spoken. The number lands, the silence stretches, and they rush in to fill it. What they fill it with is always a gift to the other side.",
             "Silence is not empty. It is the only moment in a conversation when the other person has to do the work. Count to five before you answer any offer, and let the first breath belong to them.",
             "I learned this from a carpet seller who never once named a price. He would unroll the carpet, look at it as if he had not seen it before, and wait. Customers bid against themselves."],
            ["The pause works because it is ambiguous. A quick no tells the other side where the wall is. A quiet moment tells them nothing, and people who are told nothing begin to explain themselves.",
             "Practise it where nothing is at stake. Let a friend finish, and count. The first week it feels rude. The second week you notice how often the most useful sentence comes third.",
             "There is one place where the pause does harm: when somebody has just told you something that hurts. Then silence reads as coldness, and the right move is to say what you heard."],
            ["A question asked early is worth ten arguments made late. Before you say what you want, ask what would make this easy for them to say yes to.",
             "The question must be real. People can smell a question that is only a statement wearing a hat. If you already know the answer you want, make the statement and be honest about it.",
             "Write down three questions before any meeting that matters. You will use one. The other two will keep you calm, which is what they are for."],
            ["When you repeat the last three words of what someone said, they nearly always go on. It feels foolish from the inside and like attention from the outside.",
             "Do not mirror anger. Name it instead. It sounds as if this has cost you a lot of time is a sentence that has ended more fights than any apology.",
             "Asking is not the same as interrogating. After two questions, give something of your own."],
            ["Name your number first when you know the range, and never when you do not. The first number spoken pulls every later number towards it, like a boat tied to a pier.",
             "A round number sounds like a wish. An exact number sounds like a calculation. Ask for 21,400 and be ready to show the sum behind it.",
             "The fair number is the one you can explain to a stranger without lowering your eyes."],
            ["Never give a concession without naming its price. If you take something off the table, say what it is worth, and ask what comes back for it.",
             "Three small steps back teach the other side that there is always a fourth. One step, with a reason, teaches them that you have arrived.",
             "If the number cannot move, let something else move: the date, the title, the review in six months. Money is only the part of an offer that is easiest to count."],
            ["Every no should have a door in it. No, unless; no, but in March; no to this, yes to that. A closed no ends the talk. A no with a door in it hands them the next question.",
             "End the meeting before you are finished. Say what was agreed, say what is open, and name the day. What has no day has no owner.",
             "Write to them the same evening. Four lines are enough: thank you, what we agreed, what is open, when we speak."],
            ["Leave them something to tell at home. People rarely defend a deal because it was good; they defend it because they can tell the story of how they got it.",
             "And if it fails, fail warmly. The table you leave politely is the table you are called back to.",
             "The quiet table is not the one where nobody speaks. It is the one where nobody has to raise their voice."],
        ]
        var out = [BookPage(text: "# The Quiet Table\n\nMara Ellison\n\nHow to ask for what you want without raising your voice", label: "i", section: 0)]
        for round in 0..<3 {
            for (i, paragraphs) in body.enumerated() {
                let section = min(3, i / 2)
                var t = paragraphs
                if round == 0, i % 2 == 0 { t.insert("# \(section + 1). \(chapters[section])", at: 0) }
                if round > 0 { t = Array(t.reversed()) + ["Example \(round * 8 + i): the same thing, seen from the other chair."] }
                out.append(BookPage(text: t.joined(separator: "\n\n"), label: nil, section: section))
            }
        }
        // Sections must follow the pages: three rounds of examples belong to the chapter they illustrate.
        let front = out.removeFirst()
        let sorted = out.enumerated().sorted { ($0.element.section, $0.offset) < ($1.element.section, $1.offset) }.map { $0.element }
        return ([front] + sorted).enumerated().map { i, p in BookPage(text: p.text, label: i == 0 ? "i" : "\(i)", section: p.section) }
    }

    /// The page a sentence stands on, so that the invented notes point at real pages.
    private static func page(_ words: String) -> Int? {
        let w = Reading.plain(words)
        return quietPages().firstIndex { Reading.plain($0.text).contains(w) }.map { $0 + 1 }
    }

    private static func concept(_ id: String, _ name: String, _ kind: String, _ weight: Int, _ idea: String, _ how: String, _ when: String, _ not: String, _ quote: String) -> Concept {
        Concept(id: id, name: name, kind: kind, idea: idea, how: how, when: when, whenNot: not, quote: quote, page: page(quote), weight: weight, checked: true)
    }

    private static func notes() -> BookNotes {
        let concepts = [
            concept("c1", "The five-second pause", "Technique", 5, "After an offer, whoever speaks first gives something away. The pause makes the other side work.",
                    "Count to five in your head, keep your face friendly, then ask a question or repeat the number.", "Right after a number, an objection or an ultimatum.",
                    "When somebody has just told you something painful: then say what you heard.", "Count to five before you answer any offer, and let the first breath belong to them."),
            concept("c2", "Ask before you tell", "Principle", 5, "Early questions show what the other side needs, which is cheaper than arguing against what they say.",
                    "Write three real questions before the meeting. Open with the one about what makes a yes easy.", "In the first ten minutes, before positions harden.",
                    "When you already know the answer you want. Then say it plainly.", "A question asked early is worth ten arguments made late."),
            concept("c3", "The exact number", "Technique", 4, "The first number pulls later ones towards it, and an exact one sounds calculated.",
                    "Work out the sum, name it to the last hundred, and show how you got there.", "When you know the usual range.",
                    "When you do not know the range: let them speak first.", "An exact number sounds like a calculation."),
            concept("c4", "No with a door", "Technique", 4, "A refusal that names a condition keeps the talk alive and hands over the next step.",
                    "Say no, unless … or no, but in March.", "When you must refuse and still want the deal.", "When the answer is final. Then don't raise hopes.",
                    "A no with a door in it hands them the next question."),
            concept("c5", "Price every concession", "Rule", 4, "Free steps back teach the other side to wait for more.",
                    "Name what the step is worth and ask what comes back for it.", "Whenever you give way.", "For small courtesies.",
                    "Never give a concession without naming its price."),
            concept("c6", "Same-evening note", "Habit", 3, "What was agreed gets fixed while both still remember it the same way.",
                    "Four lines: thanks, agreed, open, next date.", "The evening of every meeting that matters.", "",
                    "What has no day has no owner."),
        ]
        let report = BookReport(
            line: "You get more by leaving room than by pushing: pause, ask, name a fair number, and keep a door open.",
            thesis: "Ellison argues that pressure makes people defend themselves, while silence, honest questions and exact numbers make them think. A negotiation is won by whoever stays calm enough to let the other side do the work.",
            readers: "Anyone who has to ask for something: a raise, a price, a favour, a truce.",
            together: "The four chapters follow the order of a real talk. The pause creates room, questions fill it with facts, the number turns the facts into a proposal, and the open door carries what is left into the next meeting.",
            concepts: concepts,
            chapters: [
                ChapterGist(title: "The Pause", from: 1, to: 7, gist: "Silence after an offer makes the other side explain itself."),
                ChapterGist(title: "Asking Before Telling", from: 8, to: 13, gist: "Real questions, asked early, show what a yes would need."),
                ChapterGist(title: "The Fair Number", from: 14, to: 19, gist: "Go first when you know the range, be exact, and price every step back."),
                ChapterGist(title: "Leaving a Door Open", from: 20, to: 25, gist: "Refuse with a condition, end early, and write the same evening."),
            ],
            limits: ["Nearly every example is a talk between two people; groups are not covered.", "The book gives no evidence beyond the author's own stories."],
            uses: [BookUse(situation: "Asking for a raise", why: "The number chapter gives you the exact opening."), BookUse(situation: "Calming an angry customer", why: "Naming the anger comes before any solution.")],
            made: Date().addingTimeInterval(-86_400), models: "Opus 5.6")
        var n = BookNotes()
        n.parts = [PartNotes(from: 1, to: 25, chapters: report.chapters, concepts: concepts, hits: [])]
        n.report = report
        n.retention = retention()
        n.chat = [
            ChatLine(id: "q1", mine: true, text: "When does the pause backfire?"),
            ChatLine(id: "a1", mine: false, text: "In one case, says the author: when somebody has just told you something that hurts. **Silence then reads as coldness**, so say back what you heard instead [p. 3].\n\nThree signs that you are in that case:\n- They have stopped looking at you.\n- They speak about people, not about numbers.\n- They repeat themselves [p. 9]."),
        ]
        return n
    }

    private static func retention() -> Retention {
        func pic(_ n: Int, _ word: String, _ idea: String, _ sound: String, _ scene: String, _ decode: String, _ pegScene: String, _ place: String, _ placeScene: String, _ link: String, _ color: String, _ quote: String, _ svg: String?) -> MemoryPicture {
            MemoryPicture(id: "p\(n)", number: n, keyword: word, idea: idea, sound: sound, scene: scene, decode: decode, peg: Answers.pegs[safe: n - 1] ?? "", pegScene: pegScene,
                          place: place, placeScene: placeScene, link: link, color: color, page: page(quote), svg: svg)
        }
        return Retention(
            crux: "Leave room: pause, ask, name an exact number, and never close the door.",
            pictures: [
                pic(1, "Paws", "Pause for five seconds before you answer any offer.", "pause → paws",
                    "A giant orange cat slams five enormous paws on the negotiating table, one after the other, BOOM, BOOM, and nobody dares to speak until the fifth.",
                    "Five paws = five seconds of silence. The table = the offer on it.", "The cat is wearing your best tie, and it is strangling the other side's lawyer.",
                    "front door", "The cat blocks your front door with five paws; you cannot get in until you have counted them.",
                    "The fifth paw bursts open and hundreds of question marks fly out.", "#D9822B", "Count to five before you answer any offer", catDrawing),
                pic(2, "Hook", "Ask a real question before you say what you want.", "question mark → fish hook",
                    "You fish with a neon question mark as a hook, and up comes a screaming, dripping boss who tells you everything before he hits the deck.",
                    "The question mark hook = the question. The talking catch = what they need.", "Noah stands on the ark, fishing with question marks, and pulls up two of every boss.",
                    "hallway", "Question marks hang from the coat hooks and drip on your shoes.", "The boss coughs up a golden calculator.", "#2F7F9E", "A question asked early is worth ten arguments made late", hookDrawing),
                pic(3, "Calculator", "Name an exact number and show the sum.", "exact → axe-act: an axe that acts",
                    "An axe in a top hat acts on a stage, chopping a fat round zero into 21,400 tiny glowing coins.",
                    "The chopped zero = no round numbers. The coins = the exact sum.", "Ma throws the axe across the kitchen and counts the coins aloud.",
                    "kitchen", "The axe dances on the stove, coins pop like popcorn.", "The coins roll against a door and it swings open.", "#C9A227", "An exact number sounds like a calculation", nil),
                pic(4, "Door", "Say no with a door in it.", "no → a nose with a door",
                    "A mountain-high nose shouts NO, then a tiny door in its nostril opens and a butler with a tray waves you in.",
                    "The nose = no. The butler's door = the condition.", "The nose is baked into a loaf of rye, and the door is the crust.",
                    "living room", "The nose sits on your sofa; the television is the door.", "The butler hands you a price tag the size of a sail.", "#8E4B6E", "A no with a door in it hands them the next question", nil),
                pic(5, "Price tag", "Name the price of every concession.", "concession → a cone session",
                    "Ice-cream cones march past a judge who staples a flapping price tag to each melting nose.",
                    "Cones = concessions. The tag = what it costs.", "The judge bangs the hammer of the law and ice cream explodes over the court.",
                    "bathroom", "Your bath is full of cones, each with a tag.", "A tag turns into an envelope and lands in the moonlight.", "#4C7A5A", "Never give a concession without naming its price", nil),
                pic(6, "Moon letter", "Write the four-line note the same evening.", "evening note → a singing note in the evening",
                    "The moon licks a stamp as big as a house and slaps it on your forehead: four lines, and off you fly.",
                    "The moon = the same evening. Four lines = the note.", "The stamp sticks to a shoe that walks to the letter box by itself.",
                    "bedroom", "The moon lies in your bed, writing.", "The stamp grows paws: it is the cat again.", "#4F5D95", "What has no day has no owner", nil),
            ],
            center: "Leave room",
            branches: [
                MindBranch(word: "PAUSE", color: "#D9822B", twigs: ["five", "breathe", "face"]),
                MindBranch(word: "ASK", color: "#2F7F9E", twigs: ["three", "real", "mirror"]),
                MindBranch(word: "NUMBER", color: "#C9A227", twigs: ["exact", "first", "sum"]),
                MindBranch(word: "DOOR", color: "#8E4B6E", twigs: ["unless", "March"]),
                MindBranch(word: "PRICE", color: "#4C7A5A", twigs: ["trade", "one step"]),
                MindBranch(word: "NOTE", color: "#4F5D95", twigs: ["thanks", "agreed", "open", "day"]),
            ],
            letters: "Pandas Ask Nicely During Phone Nights",
            lettersMeaning: "Pause, Ask, Number, Door, Price, Note: the order of a talk from the first offer to the evening after it.",
            made: Date().addingTimeInterval(-80_000), models: "Opus 5.6", stage: 1, due: Date().addingTimeInterval(-600),
            results: [.init(at: Date().addingTimeInterval(-79_000), right: 4, of: 6)])
    }

    private static func situations() -> [Situation] {
        func move(_ id: String, _ name: String, _ c: String, _ why: String, _ steps: [String], _ say: [String], _ moment: String, _ signs: [String], _ not: String, _ fall: String,
                  _ phase: String, _ timing: String, _ offset: Int?, _ repeats: String, _ q: String, _ quote: String, _ impact: Int) -> Move {
            Move(id: id, name: name, concept: c, why: why, steps: steps, say: say, moment: moment, signs: signs, notWhen: not, fallback: fall, phase: phase, timing: timing, offset: offset,
                 repeats: repeats, question: q, quote: quote, page: page(quote), impact: impact, checked: true)
        }
        let at = Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Date().addingTimeInterval(3 * 86_400)) ?? Date()
        let first = Plan(
            title: "Asking my manager for a raise",
            diagnosis: "You know the usual range and your results, but you tend to talk on when it goes quiet. The book's strongest help is in the ten seconds after you name your number.",
            verdict: "A very good fit: three of the six ideas apply directly.", fit: 5,
            moves: [
                move("m1", "Work out an exact number", "The exact number", "You know the range, so going first pulls the talk towards your figure.",
                     ["List this year's three results with their value.", "Write the sum down to the last hundred.", "Say it aloud five times."], ["I have worked it out: 21,400. Here is how I got there."],
                     "Two evenings before the meeting, at your desk.", ["You round up while saying it."], "If you find out that the range has changed.", "Ask for the range first.",
                     "before", "Two days before", -48 * 60, "once", "Did you work out and practise the exact number?", "An exact number sounds like a calculation.", 5),
                move("m2", "Say the number, then count to five", "The five-second pause", "You said you talk on when it goes quiet. That is where the money goes.",
                     ["Say the number once.", "Close your mouth and count to five.", "If they are silent too, ask: What are you weighing?"], ["What are you weighing?"],
                     "The moment after you have named 21,400.", ["They look down.", "They repeat the number."], "If they tell you about something personal.", "Repeat their last three words.",
                     "during", "Right after naming the number", 0, "once", "Did you stay silent for five seconds after the number?", "Count to five before you answer any offer, and let the first breath belong to them.", 5),
                move("m3", "Ask what would make a yes easy", "Ask before you tell", "The question turns your manager into someone solving it with you.",
                     ["Ask it in the first ten minutes.", "Write the answer down where they can see it."], ["What would make this easy for you to say yes to?"],
                     "After the greeting, before your number.", ["They mention a budget round."], "If time is short.", "Ask it at the end.",
                     "during", "In the first ten minutes", 0, "once", "Did you ask before you told?", "A question asked early is worth ten arguments made late.", 4),
                move("m4", "Send the four-line note", "Same-evening note", "Your manager has to carry it further, and the note is what they carry.",
                     ["Thanks.", "What we agreed.", "What is open.", "When we speak."], [], "The same evening, before eight.", [], "", "Send it the next morning.",
                     "after", "The same evening", 4 * 60, "once", "Did you send the note?", "What has no day has no owner.", 3),
            ],
            avoid: [Avoid(what: "Three small steps back", why: "They teach the other side that there is always a fourth.", page: page("Three small steps back teach the other side"))],
            cue: Cue(lines: ["Ask first: what makes a yes easy?", "21,400. Then five seconds.", "No? Then: no, unless …", "Name the day."], firstWords: "Thank you for making time. May I ask you something first?", ifStuck: "What are you weighing?"),
            firstStep: "Tonight: write down your three results of this year.", missing: ["How raises are decided in your company, and by whom."])
        var second = first
        second.review = "Asking first worked, and the pause held for two seconds instead of five. Your manager named the budget round in March: that is a door. This time, tie the number to that date."
        second.moves = Array(first.moves.dropFirst())
        let talk = Situation(id: "demo-s1", book: quiet, text: "I am meeting my manager on Friday to ask for a raise. I know the usual range. When it goes quiet I start talking and lower my own number.", goal: "21,400 or a fixed date for it",
                             at: at, created: Date().addingTimeInterval(-90_000),
                             rounds: [PlanRound(id: "r1", made: Date().addingTimeInterval(-86_000), plan: first, models: "Opus 5.6")])
        let calm = Situation(id: "demo-s2", book: quiet, text: "My neighbour shouts about the parking space almost every week.", goal: "Peace on the stairs", at: nil, created: Date().addingTimeInterval(-300_000),
                             rounds: [PlanRound(id: "r2", made: Date().addingTimeInterval(-290_000), plan: Plan(title: "Peace with the neighbour", diagnosis: "Name the anger first.", verdict: "A partial fit.", fit: 3, moves: Array(first.moves.prefix(2)), avoid: [], cue: first.cue, firstStep: "Say hello first.", missing: []), models: "Opus 5.6"),
                                      PlanRound(id: "r3", made: Date().addingTimeInterval(-20_000), outcome: "He shouted, I counted to five, and he went quiet.", plan: second, models: "Opus 5.6")])
        // Two situations for which it is the wrong book: with three better ones, and still without.
        func wrong(_ title: String, _ diagnosis: String, _ verdict: String, _ others: [OtherBook]?) -> Plan {
            Plan(title: title, diagnosis: diagnosis, verdict: verdict, fit: 1, moves: Array(first.moves.suffix(1)), avoid: [], cue: first.cue,
                 firstStep: "Write down when you went to bed and when you got up.", missing: [], others: others)
        }
        let sleep = Situation(id: "demo-s3", book: quiet, text: "Before every important day I lie awake until three.", goal: "Six hours of sleep before a big day", at: nil,
                              created: Date().addingTimeInterval(-400_000),
                              rounds: [PlanRound(id: "r4", made: Date().addingTimeInterval(-390_000), plan: wrong(
                                  "Sleeping before a big day", "Nobody sits across the table here: what keeps you awake is the effort to fall asleep. This book is about talking with other people.",
                                  "This is the wrong book. It helps you with the talk, not with the night before it. A book about sleeplessness would.", [
                                      OtherBook(title: "Say Good Night to Insomnia", author: "Gregg D. Jacobs", why: "It is a six-week programme for people who lie awake although they are tired, which is what you describe.",
                                                start: "Keep the sleep diary for one week before you change anything."),
                                      OtherBook(title: "The Sleep Book", author: "Guy Meadows", why: "It is about the struggle to fall asleep, which is what the evening before a big day brings.",
                                                start: "Begin with noticing the thoughts instead of arguing with them."),
                                      OtherBook(title: "Why We Sleep", author: "Matthew Walker", why: "It explains what one short night does to the next day, so that you can judge how much is really at stake.",
                                                start: "Take the advice on light, caffeine and fixed times first."),
                                  ]), models: "Opus 5.6")])
        let water = Situation(id: "demo-s4", book: quiet, text: "I am forty and want to learn the crawl by summer.", goal: "", at: nil, created: Date().addingTimeInterval(-500_000),
                              rounds: [PlanRound(id: "r5", made: Date().addingTimeInterval(-490_000), plan: wrong(
                                  "Learning the crawl at forty", "You need water, a teacher and a rhythm of practice.", "This is the wrong book: it says nothing about moving in water.", nil), models: "Opus 5.6")])
        return [talk, calm, sleep, water]
    }

    private static func reminders(_ s: Situation) -> [Reminder] {
        guard let p = s.rounds.last?.plan else { return [] }
        return p.moves.prefix(3).enumerated().map { i, m in
            Reminder(id: "demo-r\(i)", book: s.book, situation: s.id, move: m.id, title: m.name, text: m.steps.first ?? "", question: m.question, at: Date().addingTimeInterval(Double(i) * 86_400 - 7_200),
                     repeats: i == 1 ? "daily" : "once", on: true,
                     checks: i == 1 ? [.init(at: Date().addingTimeInterval(-3 * 86_400), answer: .yes), .init(at: Date().addingTimeInterval(-2 * 86_400), answer: .no), .init(at: Date().addingTimeInterval(-86_400), answer: .yes)] : [])
        }
    }

    // MARK: Two drawings, as Claude would make them

    private static let catDrawing = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400"><defs><radialGradient id="a" cx="50%" cy="35%" r="80%"><stop offset="0" stop-color="#ffd58a"/><stop offset="1" stop-color="#b9471f"/></radialGradient></defs>
    <rect width="400" height="400" fill="url(#a)"/><g stroke="#ffe9bd" stroke-width="5" stroke-linecap="round" opacity=".7"><path d="M40 300L10 280M360 300L390 280M60 340L20 350M340 340L380 350"/></g>
    <g><animateTransform attributeName="transform" type="translate" values="0 0;0 -10;0 0" dur="1.2s" repeatCount="indefinite"/><ellipse cx="200" cy="170" rx="110" ry="95" fill="#e8792b"/><path d="M105 125L92 45L165 88ZM295 125L308 45L235 88Z" fill="#e8792b"/><path d="M112 108L106 66L145 90ZM288 108L294 66L255 90Z" fill="#ffc9a3"/><path d="M200 78V112M172 82L178 110M228 82L222 110" stroke="#9c3f10" stroke-width="9" stroke-linecap="round"/>
    <circle cx="160" cy="160" r="27" fill="#fff8df"/><circle cx="240" cy="160" r="27" fill="#fff8df"/><ellipse cx="160" cy="162" rx="9" ry="20" fill="#1c1410"/><ellipse cx="240" cy="162" rx="9" ry="20" fill="#1c1410"/><path d="M190 196h20l-10 12z" fill="#5a1f12"/><path d="M200 208q-18 24-38 8M200 208q18 24 38 8" fill="none" stroke="#5a1f12" stroke-width="6" stroke-linecap="round"/><path d="M110 195L50 185M110 208L52 216M290 195L350 185M290 208L348 216" stroke="#fff3d0" stroke-width="4" stroke-linecap="round"/></g>
    <rect x="0" y="312" width="400" height="88" fill="#5b2a17"/><rect x="0" y="312" width="400" height="12" fill="#8a4526"/>
    <g fill="#f59a4c" stroke="#7a2c0c" stroke-width="5"><g><animateTransform attributeName="transform" type="translate" values="0 -46;0 0;0 0" keyTimes="0;.12;1" dur="2.4s" repeatCount="indefinite"/><ellipse cx="52" cy="318" rx="34" ry="24"/></g><g><animateTransform attributeName="transform" type="translate" values="0 -46;0 -46;0 0;0 0" keyTimes="0;.15;.27;1" dur="2.4s" repeatCount="indefinite"/><ellipse cx="126" cy="318" rx="34" ry="24"/></g><g><animateTransform attributeName="transform" type="translate" values="0 -46;0 -46;0 0;0 0" keyTimes="0;.3;.42;1" dur="2.4s" repeatCount="indefinite"/><ellipse cx="200" cy="318" rx="34" ry="24"/></g><g><animateTransform attributeName="transform" type="translate" values="0 -46;0 -46;0 0;0 0" keyTimes="0;.45;.57;1" dur="2.4s" repeatCount="indefinite"/><ellipse cx="274" cy="318" rx="34" ry="24"/></g><g><animateTransform attributeName="transform" type="translate" values="0 -46;0 -46;0 0;0 0" keyTimes="0;.6;.72;1" dur="2.4s" repeatCount="indefinite"/><ellipse cx="348" cy="318" rx="34" ry="24"/></g></g></svg>
    """

    private static let hookDrawing = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400"><defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffd9a0"/><stop offset=".45" stop-color="#f28f6b"/><stop offset="1" stop-color="#7b3f73"/></linearGradient></defs>
    <rect width="400" height="400" fill="url(#s)"/><circle cx="310" cy="92" r="44" fill="#fff1c4"/><path d="M0 262q50-22 100 0t100 0t100 0t100 0v138H0z" fill="#1d6f8c"/><path d="M0 290q50-18 100 0t100 0t100 0t100 0v110H0z" fill="#124a66"/>
    <g><animateTransform attributeName="transform" type="rotate" values="-3 60 60;4 60 60;-3 60 60" dur="2.6s" repeatCount="indefinite"/><path d="M-10 20L210 60" stroke="#4a2a14" stroke-width="12" stroke-linecap="round"/><path d="M210 60V120" stroke="#fffbe6" stroke-width="4"/><path d="M178 150q0-34 34-34t34 32q0 22-24 32q-12 6-12 24" fill="none" stroke="#7dffde" stroke-width="16" stroke-linecap="round"/><circle cx="210" cy="232" r="10" fill="#7dffde"/>
    <g><animateTransform attributeName="transform" type="rotate" values="-7 212 236;7 212 236;-7 212 236" dur=".7s" repeatCount="indefinite"/><circle cx="212" cy="276" r="36" fill="#f6c9a2"/><path d="M178 262q34-38 68 0z" fill="#3b2a24"/><circle cx="200" cy="272" r="6"/><circle cx="226" cy="272" r="6"/><ellipse cx="213" cy="292" rx="11" ry="13" fill="#7a1f1f"/><path d="M182 310h62l14 60h-90z" fill="#22304f"/><path d="M212 310l10 14-10 40-10-40z" fill="#e2483d"/><path d="M182 322L140 292M244 322L288 292" stroke="#22304f" stroke-width="16" stroke-linecap="round"/></g></g>
    <g fill="#bdf3ff"><circle cx="150" cy="350" r="6"><animate attributeName="cy" values="360;250;360" dur="1.4s" repeatCount="indefinite"/></circle><circle cx="286" cy="350" r="8"><animate attributeName="cy" values="365;240;365" dur="1.7s" repeatCount="indefinite"/></circle></g></svg>
    """
}
