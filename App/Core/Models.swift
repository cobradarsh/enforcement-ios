import Foundation

// Everything the app stores, one struct per thing on screen. All of it is Codable and lives in the book's own folder.

struct Book: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var author: String?
    var format: BookFormat
    /// The original's file name inside the book's folder (pictures: the first of them).
    var file: String
    var added: Date = Date()
    var pages: Int = 0
    var words: Int = 0
    /// Estimated size of the whole text for Claude.
    var tokens: Int = 0
    var sections: [BookSection] = []
    /// True when the page numbers were counted by the app (about 300 words each) because the file has none.
    var countedPages = false
    var ocrPages: Int = 0
    var warnings: [String] = []
    var cover = false
    var lastPage: Int = 1
    /// Import finished; until then only the folder and the original are there.
    var ready = false
}

/// One idea of the book.
struct Concept: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var kind: String = ""
    var idea: String = ""
    var how: String = ""
    var when: String = ""
    var whenNot: String = ""
    var quote: String = ""
    var page: Int?
    /// 1 to 5, how much of the book rests on it.
    var weight: Int = 3
    /// The quote was found word for word in the stored text.
    var checked = false
}

struct ChapterGist: Codable, Equatable, Identifiable {
    var title: String
    var from: Int
    var to: Int
    var gist: String
    var id: String { "\(from)-\(title)" }
}

/// Something in the book that fits the situation, as found while reading one part.
struct Hit: Codable, Equatable {
    var concept: String
    var why: String
    var move: String
    var moment: String
    var quote: String
    var page: Int?
    var fit: Int
    var checked = false
}

/// What reading one part of the book gave.
struct PartNotes: Codable, Equatable {
    var from: Int
    var to: Int
    var chapters: [ChapterGist] = []
    var concepts: [Concept] = []
    var hits: [Hit] = []
}

struct BookUse: Codable, Equatable, Identifiable {
    var situation: String
    var why: String
    var id: String { situation }
}

/// The in-depth analysis of a book, kept with it.
struct BookReport: Codable, Equatable {
    var line: String
    var thesis: String
    var readers: String
    var together: String
    var concepts: [Concept]
    var chapters: [ChapterGist]
    var limits: [String]
    var uses: [BookUse]
    var made: Date
    var models: String
}

/// A move of a plan: one idea from the book turned into something to do.
struct Move: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var concept: String = ""
    var why: String = ""
    var steps: [String] = []
    var say: [String] = []
    /// The best moment, the signs that it has come, and when to leave it alone.
    var moment: String = ""
    var signs: [String] = []
    var notWhen: String = ""
    var fallback: String = ""
    /// "before", "during" or "after"
    var phase: String = "during"
    var timing: String = ""
    /// Minutes from the event (negative: before it), when the plan has a date.
    var offset: Int?
    /// "once", "daily" or "weekly"
    var repeats: String = "once"
    var question: String = ""
    var quote: String = ""
    var page: Int?
    var impact: Int = 3
    var checked = false
}

struct Avoid: Codable, Equatable, Identifiable {
    var what: String
    var why: String
    var page: Int?
    var id: String { what }
}

struct Cue: Codable, Equatable {
    var lines: [String] = []
    var firstWords: String = ""
    var ifStuck: String = ""
}

struct Plan: Codable, Equatable {
    var title: String
    var diagnosis: String
    /// How far this book helps here, honestly, and 1 to 5.
    var verdict: String
    var fit: Int
    var moves: [Move]
    var avoid: [Avoid]
    var cue: Cue
    var firstStep: String
    var missing: [String]
    /// Only after "What happened?": what the outcome shows.
    var review: String?
    /// When this is the wrong book: three that fit. nil in plans that have none (all those stored before 1.1).
    var others: [OtherBook]?
}

/// A book that would serve a situation better than the one that was read. Named from what Claude knows, not from its text.
struct OtherBook: Codable, Equatable {
    var title: String
    var author: String
    /// Which part of the situation it meets, and how.
    var why: String
    /// What to read or use in it first.
    var start: String

    /// A web search for it: to see that it is the right one, and where to get it.
    var lookup: URL? {
        let words = [title, author, "book"].filter { !$0.isEmpty }.joined(separator: " ")
        return words.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "https://www.google.com/search?q=" + $0) }
    }
}

struct PlanRound: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var made: Date = Date()
    /// What the user reported before this round (empty for the first plan).
    var outcome: String = ""
    var plan: Plan
    var models: String = ""
    var thorough = true
}

/// A situation the user described, for one book, with its plans.
struct Situation: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var book: String
    var text: String
    var goal: String = ""
    var at: Date?
    var created: Date = Date()
    var rounds: [PlanRound] = []

    var title: String {
        if let t = rounds.first?.plan.title, !t.isEmpty { return t }
        let first = text.split(separator: "\n").first.map(String.init) ?? text
        return first.count > 60 ? String(first.prefix(58)) + "…" : first
    }

    /// The same situation for another book: the words, the wanted result, and the date if it is still ahead. No plans.
    func with(book: String, now: Date = Date()) -> Situation {
        Situation(book: book, text: text, goal: goal, at: at.flatMap { $0 > now ? $0 : nil }, created: now)
    }
}

/// "Enforce it": a move with a time, and what became of it.
struct Reminder: Codable, Identifiable, Equatable {
    enum Answer: String, Codable { case yes, no, skip }
    struct Check: Codable, Equatable { var at: Date; var answer: Answer }

    var id: String = UUID().uuidString
    var book: String
    var situation: String
    var move: String
    var title: String
    var text: String
    var question: String
    var at: Date
    /// "once", "daily" or "weekly"
    var repeats: String = "once"
    var on = true
    var checks: [Check] = []
}

// MARK: Retention

/// One idea to keep, as a picture that is hard to forget.
struct MemoryPicture: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var number: Int
    /// One or two words that bring the idea back.
    var keyword: String
    /// The crux it stands for.
    var idea: String
    /// The substitute word: what the keyword sounds or looks like, when it can't be pictured itself.
    var sound: String
    /// The absurd scene, told so that it can be seen, heard and felt.
    var scene: String
    /// What each part of the scene stands for.
    var decode: String
    /// Lorayne's peg for this number (tie, Noah, Ma, rye, law, shoe, cow, ivy, bee, toes …) and the scene on it.
    var peg: String
    var pegScene: String
    /// The station on the memory walk and what happens there.
    var place: String
    var placeScene: String
    /// How this picture runs into the next one (Lorayne's link).
    var link: String
    var color: String
    var page: Int?
    /// The drawing, as SVG; nil until it is made.
    var svg: String?
}

struct MindBranch: Codable, Equatable, Identifiable {
    var word: String
    var color: String
    var twigs: [String]
    var id: String { word }
}

struct Retention: Codable, Equatable {
    /// The whole matter in two or three sentences.
    var crux: String
    var pictures: [MemoryPicture]
    var center: String
    var branches: [MindBranch]
    /// First letters of the keywords as a word or a sentence.
    var letters: String
    var lettersMeaning: String
    var made: Date
    var models: String
    /// How many recall rounds were passed, and when the next one is due (10 minutes, a day, a week, a month, six months).
    var stage: Int = 0
    var due: Date?
    var results: [Recall] = []

    struct Recall: Codable, Equatable { var at: Date; var right: Int; var of: Int }

    /// Buzan's review rhythm.
    static let rhythm: [TimeInterval] = [600, 86_400, 7 * 86_400, 30 * 86_400, 182 * 86_400]
}

// MARK: Ask the book

struct ChatLine: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var mine: Bool
    var text: String
    var at: Date = Date()
    /// Pages looked at for this answer.
    var looked: [Int] = []
}

/// Everything known about one book beyond its text.
struct BookNotes: Codable, Equatable {
    var parts: [PartNotes] = []
    var report: BookReport?
    var retention: Retention?
    var chat: [ChatLine] = []
}
