<<<<<<< HEAD
import Foundation

/// Rough costs, shown before anything is sent. Real answers differ, so the screens say "about".
enum Estimate {
    /// What a run is made of.
    struct Run: Equatable {
        /// Tokens of the pages to read; 0 when the stored notes are enough.
        var pages = 0
        var parts = 0
        var report = false
        var plan = false
        var retention = false
        /// How many memory pictures to draw.
        var drawings = 0
        /// Size of the notes that are there already.
        var notes = 0
        var reader = ClaudeModel.default
        var writer = ClaudeModel.default
    }

    private static func price(_ model: String, input: Double, output: Double) -> Double {
        let m = ClaudeModel.named(model)
        let long = input > 100_000 ? m.longFactor : 1
        return (input * m.input + output * m.output) * long / 1_000_000
    }

    static func cost(_ r: Run) -> Double {
        var sum = 0.0
        if r.parts > 0 {
            let each = Double(r.pages) / Double(r.parts) + 2_500
            sum += Double(r.parts) * price(r.reader, input: each, output: 6_500)
        }
        // About 4,500 tokens of notes come out of each part.
        let notes = Double(r.notes) + Double(r.parts) * 4_500
        if r.report { sum += price(r.writer, input: notes + 1_500, output: 8_000) }
        if r.plan { sum += price(r.writer, input: notes + 25_000, output: 9_000) }
        if r.retention { sum += price(r.writer, input: 7_000, output: 7_500) }
        if r.drawings > 0 { sum += Double(r.drawings) * price(r.writer, input: 900, output: 6_000) }
        return sum
    }

    /// Minutes, for four parts read at a time.
    static func minutes(_ r: Run) -> Double {
        var s = 0.0
        if r.parts > 0 { s += (Double(r.parts) / 4).rounded(.up) * 110 }
        if r.report { s += 100 }
        if r.plan { s += 110 }
        if r.retention { s += 90 }
        if r.drawings > 0 { s += (Double(r.drawings) / 4).rounded(.up) * 75 }
        return s / 60
    }

    /// How far along something that takes about `expected` seconds is after `seconds`: it always moves on and never
    /// says finished.
    static func progress(after seconds: Double, expected: Double) -> Double {
        0.97 * (1 - exp(-1.9 * max(0, seconds) / max(1, expected)))
    }

    static func dollars(_ v: Double) -> String {
        if v < 0.01 { return "under $0.01" }
        return String(format: "$%.2f", v)
    }

    static func time(_ minutes: Double) -> String {
        let m = max(1, Int(minutes.rounded(.up)))
        return m == 1 ? "a minute" : "\(m) minutes"
    }
}
=======
import Foundation

/// Rough costs, shown before a request is made. Pictures cost about (width / 28) x (height / 28) tokens.
enum Estimate {
    static func imageTokens(_ w: Int, _ h: Int) -> Int {
        Int((Double(w) / 28).rounded(.up) * (Double(h) / 28).rounded(.up))
    }

    /// An occasion: venue research with web search, then the styling request with every piece's picture.
    static func ask(items: Int, model: String) -> Double {
        let m = ClaudeModel.named(model)
        let research = 14_000.0 * m.input + 2_500 * m.output
        let pieces = Double(items) * (Double(imageTokens(448, 448)) * 0.8 + 45)
        let photos = 6.0 * Double(imageTokens(1024, 683)) + Double(imageTokens(1024, 1400))
        let styling = (3_500 + pieces + photos) * m.input + 8_000 * m.output
        return (research + styling) / 1_000_000 + 4 * 0.01
    }

    /// A mirror check: the photo, the face, every piece's picture, and the report.
    static func mirror(items: Int, model: String) -> Double {
        let m = ClaudeModel.named(model)
        let pieces = Double(min(items, 160)) * (Double(imageTokens(448, 448)) * 0.8 + 45)
        let input = 4_000 + Double(imageTokens(1536, 2048)) + Double(imageTokens(768, 768)) + pieces
        return (input * m.input + 6_000 * m.output) / 1_000_000
    }

    /// Cataloguing pieces, six to a request.
    static func tagging(items: Int, model: String) -> Double {
        let m = ClaudeModel.named(model)
        let input = 2_000 * ceil(Double(items) / 6) + Double(items) * Double(imageTokens(768, 768))
        return (input * m.input + Double(items) * 260 * m.output) / 1_000_000
    }

    /// How far along something that takes about `expected` seconds is after `seconds`. A guess (nobody knows how long
    /// the stylist will think): it always moves on and never says finished.
    static func progress(after seconds: Double, expected: Double) -> Double {
        0.97 * (1 - exp(-1.9 * max(0, seconds) / max(1, expected)))
    }

    static func dollars(_ v: Double) -> String {
        if v < 0.01 { return "under $0.01" }
        return String(format: "$%.2f", v)
    }
}
>>>>>>> books
