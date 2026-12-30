import SwiftUI
import UIKit

/// The app's own icons. Each is drawn on a 24-point grid in four layers (a body, solid details, lines, and a bold
/// mark), kept as path data, so it is sharp at any size on any screen: small in a list, or large as a picture.
enum Glyph: String, CaseIterable {
    case library, situation, enforce, me, upload, scan, photos, files, book, page, search, ask, cue, bell, brain
    case chain, peg, mindmap, walk, test, moment, sign, steps, speak, avoid, fallback, quote, lock, transfer, key
    case palette, text, coin, model, trash, outcome, target, spark, play, pause, share, report, camera, concept, star
}

/// The artwork of one icon. Path data in capital letters, everything separated by spaces: M L H V C Q Z as in SVG,
/// O (circle: x y r), E (ellipse: x y rx ry), R (rounded rectangle: x y width height radius) and U (arc: x y r from
/// to, in degrees, clockwise from the right).
struct GlyphArt {
    let back: Path
    let spot: Path
    let line: Path
    let mark: Path

    init(back: String = "", spot: String = "", line: String = "", mark: String = "") {
        self.back = GlyphArt.path(back)
        self.spot = GlyphArt.path(spot)
        // "=" in the lines stands for the outline of the body.
        self.line = GlyphArt.path(line.replacingOccurrences(of: "=", with: back))
        self.mark = GlyphArt.path(mark)
    }

    nonisolated static func of(_ glyph: Glyph) -> GlyphArt { table[glyph] ?? GlyphArt(back: "O 12 12 9", line: "=") }

    nonisolated(unsafe) private static let table: [Glyph: GlyphArt] = {
        var t: [Glyph: GlyphArt] = [:]
        for g in Glyph.allCases { t[g] = GlyphArt.draw(g) }
        return t
    }()

    private struct Reader {
        let tokens: [Substring]
        var at = 0

        mutating func number() -> CGFloat {
            guard at < tokens.count, let v = Double(tokens[at]) else { at += 1; return 0 }
            at += 1
            return CGFloat(v)
        }

        mutating func point() -> CGPoint {
            let x = number()
            let y = number()
            return CGPoint(x: x, y: y)
        }
    }

    nonisolated static func path(_ text: String) -> Path {
        var p = Path()
        var r = Reader(tokens: text.split(separator: " "))
        while r.at < r.tokens.count {
            let command = r.tokens[r.at]
            r.at += 1
            switch command {
            case "M": p.move(to: r.point())
            case "L": p.addLine(to: r.point())
            case "H":
                let x = r.number()
                p.addLine(to: CGPoint(x: x, y: p.currentPoint?.y ?? 0))
            case "V":
                let y = r.number()
                p.addLine(to: CGPoint(x: p.currentPoint?.x ?? 0, y: y))
            case "C":
                let a = r.point()
                let b = r.point()
                let end = r.point()
                p.addCurve(to: end, control1: a, control2: b)
            case "Q":
                let a = r.point()
                let end = r.point()
                p.addQuadCurve(to: end, control: a)
            case "Z": p.closeSubpath()
            case "O":
                let c = r.point()
                let radius = r.number()
                p.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            case "E":
                let c = r.point()
                let rx = r.number()
                let ry = r.number()
                p.addEllipse(in: CGRect(x: c.x - rx, y: c.y - ry, width: rx * 2, height: ry * 2))
            case "R":
                let o = r.point()
                let w = r.number()
                let h = r.number()
                let radius = r.number()
                p.addRoundedRect(in: CGRect(x: o.x, y: o.y, width: w, height: h), cornerSize: CGSize(width: radius, height: radius), style: .continuous)
            case "U":
                let c = r.point()
                let radius = r.number()
                let from = Double(r.number())
                let to = Double(r.number())
                arc(&p, c, radius, from, to)
            default: break
            }
        }
        return p
    }

    /// An arc as short straight steps (3 degrees each: smooth at any size an icon is shown).
    private nonisolated static func arc(_ p: inout Path, _ c: CGPoint, _ radius: CGFloat, _ from: Double, _ to: Double) {
        let steps = max(2, Int((abs(to - from) / 3).rounded(.up)))
        for i in 0...steps {
            let degrees: Double = from + (to - from) * Double(i) / Double(steps)
            let a: Double = degrees * Double.pi / 180
            let point = CGPoint(x: c.x + radius * CGFloat(cos(a)), y: c.y + radius * CGFloat(sin(a)))
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
    }

    private nonisolated static func draw(_ g: Glyph) -> GlyphArt {
        switch g {
        case .library:
            return GlyphArt(back: "R 3.4 4.4 4.4 14.8 1 R 8.9 7 3.9 12.2 1 M 14.3 7.9 L 17.9 6.8 L 21.4 18 L 17.8 19.1 Z",
                            spot: "R 4.8 7 1.6 3 0.6 R 10 9.4 1.7 2.2 0.6 M 15.5 10.9 L 18.7 9.9 L 19.2 11.5 L 16 12.5 Z",
                            line: "= M 2.4 21.1 H 21.6")
        case .situation:
            return GlyphArt(back: "O 12 12 9.2",
                            spot: "M 16.8 7.2 L 13.8 13.8 L 7.2 16.8 L 10.2 10.2 Z",
                            line: "= M 12 2.8 V 4.8 M 12 19.2 V 21.2 M 2.8 12 H 4.8 M 19.2 12 H 21.2 M 16.8 7.2 L 13.8 13.8 L 7.2 16.8 L 10.2 10.2 Z")
        case .enforce:
            return GlyphArt(back: "M 12 2.5 C 14.6 4.5 17.4 5.4 20.2 5.6 C 20.5 13.5 17.7 18.8 12 21.6 C 6.3 18.8 3.5 13.5 3.8 5.6 C 6.6 5.4 9.4 4.5 12 2.5 Z",
                            line: "=",
                            mark: "M 7.9 12 L 11 15.1 L 16.4 8.8")
        case .me:
            return GlyphArt(back: "O 12 12 9.2",
                            spot: "O 12 9.5 3.4 M 5.8 18.8 C 7 15.7 9.3 14.5 12 14.5 C 14.7 14.5 17 15.7 18.2 18.8 C 16.5 20.3 14.4 21.2 12 21.2 C 9.6 21.2 7.5 20.3 5.8 18.8 Z",
                            line: "= O 12 9.5 3.4 M 5.8 18.8 C 7 15.7 9.3 14.5 12 14.5 C 14.7 14.5 17 15.7 18.2 18.8")
        case .upload:
            return GlyphArt(back: "M 12 14.4 C 9.4 12.6 6.2 12 2.6 12.3 V 20 C 6.2 19.7 9.4 20.3 12 21.9 C 14.6 20.3 17.8 19.7 21.4 20 V 12.3 C 17.8 12 14.6 12.6 12 14.4 Z",
                            line: "= M 12 14.4 V 21.9",
                            mark: "M 12 11.2 V 2.6 M 8.2 6.3 L 12 2.5 L 15.8 6.3")
        case .scan:
            return GlyphArt(back: "R 6.8 5 10.4 14 1.5",
                            line: "= M 2.8 7.2 V 4.5 C 2.8 3.5 3.5 2.8 4.5 2.8 H 7.2 M 16.8 2.8 H 19.5 C 20.5 2.8 21.2 3.5 21.2 4.5 V 7.2 M 21.2 16.8 V 19.5 C 21.2 20.5 20.5 21.2 19.5 21.2 H 16.8 M 7.2 21.2 H 4.5 C 3.5 21.2 2.8 20.5 2.8 19.5 V 16.8 M 9.4 8.4 H 14.6 M 9.4 15.6 H 12.8",
                            mark: "M 2.6 12 H 21.4")
        case .photos:
            return GlyphArt(back: "R 2.8 6.6 15.6 14 2.2",
                            spot: "M 4.2 18.9 L 8.6 12.7 L 11.5 16.2 L 13.3 14.2 L 17 18.9 Z O 13.7 10.4 1.5",
                            line: "= M 6.8 3.4 H 18.9 C 20.3 3.4 21.3 4.4 21.3 5.8 V 16.8 M 4.2 18.4 L 8.6 12.7 L 11.5 16.2 L 13.3 14.2 L 16.9 18.4")
        case .files:
            return GlyphArt(back: "M 2.8 7.7 C 2.8 6.6 3.6 5.8 4.7 5.8 H 9.4 L 11.5 8.4 H 19.3 C 20.4 8.4 21.2 9.2 21.2 10.3 V 18.9 C 21.2 20 20.4 20.8 19.3 20.8 H 4.7 C 3.6 20.8 2.8 20 2.8 18.9 Z",
                            spot: "M 8.6 5.8 V 4.3 C 8.6 3.4 9.2 2.8 10.1 2.8 H 16.9 C 17.8 2.8 18.4 3.4 18.4 4.3 V 8.4 H 11.5 L 9.4 5.8 Z",
                            line: "= M 8.6 5.4 V 4.3 C 8.6 3.4 9.2 2.8 10.1 2.8 H 16.9 C 17.8 2.8 18.4 3.4 18.4 4.3 V 8 M 6.2 17.2 H 11")
        case .book:
            return GlyphArt(back: "M 12 6 C 9.4 4.2 6.2 3.6 2.6 3.9 V 18 C 6.2 17.7 9.4 18.4 12 20.2 C 14.6 18.4 17.8 17.7 21.4 18 V 3.9 C 17.8 3.6 14.6 4.2 12 6 Z",
                            line: "= M 12 6 V 20.2 M 5.4 8 C 6.8 8 8 8.2 9.2 8.8 M 5.4 11.2 C 6.8 11.2 8 11.4 9.2 12 M 5.4 14.4 C 6.8 14.4 8 14.6 9.2 15.2 M 18.6 8 C 17.2 8 16 8.2 14.8 8.8 M 18.6 11.2 C 17.2 11.2 16 11.4 14.8 12 M 18.6 14.4 C 17.2 14.4 16 14.6 14.8 15.2")
        case .page:
            return GlyphArt(back: "M 6.3 2.6 H 14.2 L 19.4 7.8 V 19.7 C 19.4 20.7 18.7 21.4 17.7 21.4 H 6.3 C 5.3 21.4 4.6 20.7 4.6 19.7 V 4.3 C 4.6 3.3 5.3 2.6 6.3 2.6 Z",
                            spot: "M 14.2 2.6 L 19.4 7.8 H 15.8 C 14.8 7.8 14.2 7.2 14.2 6.2 Z",
                            line: "= M 14.2 2.6 V 6.2 C 14.2 7.2 14.8 7.8 15.8 7.8 H 19.4 M 8 11.4 H 16 M 8 14.5 H 16 M 8 17.6 H 12.8")
        case .search:
            return GlyphArt(back: "O 10.2 10.2 7.2",
                            line: "= M 7.4 8.8 H 13 M 7.4 11.8 H 11.4",
                            mark: "M 15.6 15.6 L 21.2 21.2")
        case .ask:
            return GlyphArt(back: "M 5.4 2.8 H 18.6 C 20.2 2.8 21.4 4 21.4 5.6 V 14.2 C 21.4 15.8 20.2 17 18.6 17 H 11.9 L 6.9 21.4 V 17 H 5.4 C 3.8 17 2.6 15.8 2.6 14.2 V 5.6 C 2.6 4 3.8 2.8 5.4 2.8 Z",
                            spot: "O 12.1 13.8 1.1",
                            line: "=",
                            mark: "M 9.6 8 C 9.8 6.6 10.8 5.8 12.1 5.8 C 13.6 5.8 14.6 6.6 14.6 7.9 C 14.6 9.7 12.1 9.6 12.1 11.4")
        case .cue:
            return GlyphArt(back: "M 4.6 8.6 L 17.4 5.7 C 18.4 5.5 19.2 6 19.4 7 L 21.4 16 C 21.6 17 21.1 17.8 20.1 18 L 7.3 20.9 C 6.3 21.1 5.5 20.6 5.3 19.6 L 3.3 10.6 C 3.1 9.6 3.6 8.8 4.6 8.6 Z",
                            spot: "M 17 10.6 L 17.8 12.6 L 19.8 13.4 L 17.8 14.2 L 17 16.2 L 16.2 14.2 L 14.2 13.4 L 16.2 12.6 Z",
                            line: "= M 5.4 5.6 L 15.2 3.2 M 7.2 12.7 L 13 11.4 M 8 16.3 L 12 15.4")
        case .bell:
            return GlyphArt(back: "M 12 3.6 C 8.5 3.6 6.2 6 6.2 9.4 C 6.2 13.6 4.9 15 3.7 16.2 C 3.2 16.8 3.6 17.7 4.3 17.7 H 19.7 C 20.4 17.7 20.8 16.8 20.3 16.2 C 19.1 15 17.8 13.6 17.8 9.4 C 17.8 6 15.5 3.6 12 3.6 Z",
                            spot: "M 9.5 19.5 H 14.5 C 14.3 21 13.3 21.9 12 21.9 C 10.7 21.9 9.7 21 9.5 19.5 Z",
                            line: "= M 12 3.6 V 2.2 M 9.5 19.5 H 14.5 C 14.3 21 13.3 21.9 12 21.9 C 10.7 21.9 9.7 21 9.5 19.5 Z M 9 9.4 C 9 7.7 10 6.6 11.4 6.4")
        case .brain:
            return GlyphArt(back: "M 11.5 4.6 C 10.4 2.8 7.7 2.9 6.8 4.8 C 4.8 4.8 3.7 6.7 4.4 8.4 C 2.6 9.4 2.4 11.8 3.8 13.2 C 2.9 15.2 4 17.3 6.1 17.6 C 6.7 19.9 9.8 21 11.5 19.2 Z M 12.5 4.6 C 13.6 2.8 16.3 2.9 17.2 4.8 C 19.2 4.8 20.3 6.7 19.6 8.4 C 21.4 9.4 21.6 11.8 20.2 13.2 C 21.1 15.2 20 17.3 17.9 17.6 C 17.3 19.9 14.2 21 12.5 19.2 Z",
                            line: "= M 6.6 8.6 C 8.2 8 9.5 9 9.2 10.6 M 4 12.8 C 5.6 12.2 7.2 13 7.2 14.6 M 8.6 16.6 C 9 15.4 10.2 15 11.5 15.6 M 17.4 8.6 C 15.8 8 14.5 9 14.8 10.6 M 20 12.8 C 18.4 12.2 16.8 13 16.8 14.6 M 15.4 16.6 C 15 15.4 13.8 15 12.5 15.6")
        case .chain:
            return GlyphArt(back: "R 1.9 8 11.4 8 4 R 10.7 8 11.4 8 4",
                            line: "M 9.9 16 H 5.9 C 3.7 16 1.9 14.2 1.9 12 C 1.9 9.8 3.7 8 5.9 8 H 9.3 C 11.5 8 13.3 9.8 13.3 12 C 13.3 12.7 13.1 13.4 12.8 14 M 14.1 8 H 18.1 C 20.3 8 22.1 9.8 22.1 12 C 22.1 14.2 20.3 16 18.1 16 H 14.7 C 12.5 16 10.7 14.2 10.7 12 C 10.7 11.3 10.9 10.6 11.2 10")
        case .peg:
            return GlyphArt(back: "R 2.4 2.9 19.2 4.8 1.7 R 6.4 12.4 11.2 9 1.6",
                            spot: "O 5.9 5.3 1.15 O 12 5.3 1.15 O 18.1 5.3 1.15 M 7.9 19.8 L 10.6 15.9 L 12.5 18.2 L 13.8 16.8 L 16.1 19.8 Z",
                            line: "= M 12 6.4 L 8.3 12.4 M 12 6.4 L 15.7 12.4")
        case .mindmap:
            return GlyphArt(back: "E 12 12 4.3 3.2",
                            spot: "O 4.6 5.2 2.1 O 19.5 4.8 2.1 O 4.4 18.9 2.1 O 19.6 18.9 2.1",
                            line: "= M 8.6 10 C 7 9 7.8 6.4 6.6 5.8 M 15.4 10 C 17 9 16.2 6 17.6 5.4 M 8.6 14 C 7 15 7.8 17.6 6.4 18.3 M 15.4 14 C 17 15 16.2 17.6 17.6 18.3 O 4.6 5.2 2.1 O 19.5 4.8 2.1 O 4.4 18.9 2.1 O 19.6 18.9 2.1")
        case .walk:
            return GlyphArt(back: "M 7.4 2.4 C 10 2.4 10.8 5.6 10.1 8.6 C 9.6 10.7 5.8 10.8 5.1 8.8 C 4.3 6.2 5 2.4 7.4 2.4 Z M 5.7 11.9 C 6.9 12.4 8.5 12.4 9.8 11.8 C 10.1 14.2 9.1 15.5 7.9 15.5 C 6.5 15.5 5.6 14.1 5.7 11.9 Z M 16.6 8.5 C 14 8.5 13.2 11.7 13.9 14.7 C 14.4 16.8 18.2 16.9 18.9 14.9 C 19.7 12.3 19 8.5 16.6 8.5 Z M 18.3 18 C 17.1 18.5 15.5 18.5 14.2 17.9 C 13.9 20.3 14.9 21.6 16.1 21.6 C 17.5 21.6 18.4 20.2 18.3 18 Z",
                            line: "=")
        case .test:
            return GlyphArt(back: "R 2.8 6.2 13.4 15.2 2.2",
                            spot: "O 9.5 17.8 1.1",
                            line: "= M 6.8 2.9 H 18.6 C 20.1 2.9 21.3 4.1 21.3 5.6 V 17.6",
                            mark: "M 7 11.7 C 7.2 10.2 8.2 9.4 9.5 9.4 C 11 9.4 12 10.2 12 11.5 C 12 13.3 9.5 13.3 9.5 15.2")
        case .moment:
            return GlyphArt(back: "O 12 12 9.2",
                            spot: "M 12 12 V 4.9 C 15.9 4.9 19.1 8.1 19.1 12 Z",
                            line: "=",
                            mark: "M 12 6.6 V 12 L 15.9 14.3")
        case .sign:
            return GlyphArt(back: "M 2.2 12.6 C 4.4 8.2 7.9 5.9 12 5.9 C 16.1 5.9 19.6 8.2 21.8 12.6 C 19.6 17 16.1 19.3 12 19.3 C 7.9 19.3 4.4 17 2.2 12.6 Z",
                            spot: "O 12 12.6 3.4",
                            line: "= O 12 12.6 3.4 M 12 2.2 V 3.6 M 6.2 3.8 L 7 5 M 17.8 3.8 L 17 5")
        case .steps:
            return GlyphArt(back: "M 2.6 21.2 V 17.2 H 7.3 V 13.2 H 12 V 9.2 H 21.4 V 21.2 Z",
                            spot: "M 16.7 2.6 L 21.4 4.4 L 16.7 6.2 Z",
                            line: "= M 16.7 9.2 V 2.6 L 21.4 4.4 L 16.7 6.2")
        case .speak:
            return GlyphArt(back: "M 5.4 2.8 H 18.6 C 20.2 2.8 21.4 4 21.4 5.6 V 14.2 C 21.4 15.8 20.2 17 18.6 17 H 17.1 V 21.4 L 12.1 17 H 5.4 C 3.8 17 2.6 15.8 2.6 14.2 V 5.6 C 2.6 4 3.8 2.8 5.4 2.8 Z",
                            line: "=",
                            mark: "M 7 7.8 H 17 M 7 12 H 13.2")
        case .avoid:
            return GlyphArt(back: "O 12 12 9.2",
                            line: "=",
                            mark: "M 5.6 5.6 L 18.4 18.4")
        case .fallback:
            return GlyphArt(back: "O 12 12 9.2",
                            spot: "M 20.2 16.2 Q 18.9 18.9 16.2 20.2 L 13.8 15.5 L 15.5 13.8 Z M 3.8 16.2 Q 5.1 18.9 7.8 20.2 L 10.2 15.5 L 8.5 13.8 Z M 20.2 7.8 Q 18.9 5.1 16.2 3.8 L 13.8 8.5 L 15.5 10.2 Z M 3.8 7.8 Q 5.1 5.1 7.8 3.8 L 10.2 8.5 L 8.5 10.2 Z",
                            line: "= O 12 12 3.9")
        case .quote:
            return GlyphArt(back: "M 3.4 13.4 C 3.4 9.2 5.4 6.2 9.4 4.9 L 10.4 7.2 C 8.2 8.1 7 9.4 6.9 11.2 H 10.4 V 18.2 H 3.4 Z M 13.6 13.4 C 13.6 9.2 15.6 6.2 19.6 4.9 L 20.6 7.2 C 18.4 8.1 17.2 9.4 17.1 11.2 H 20.6 V 18.2 H 13.6 Z",
                            line: "=")
        case .lock:
            return GlyphArt(back: "R 4.2 10.2 15.6 11.4 2.6",
                            spot: "O 12 14.9 1.7 M 11.3 15.4 H 12.7 L 13.2 18.9 H 10.8 Z",
                            line: "= M 7.4 10.2 V 7.3 C 7.4 4.5 9.4 2.4 12 2.4 C 14.6 2.4 16.6 4.5 16.6 7.3 V 10.2")
        case .transfer:
            return GlyphArt(back: "R 1.8 4 6 16 1.7 R 16.2 4 6 16 1.7",
                            line: "= M 4 17.6 H 5.6 M 18.4 17.6 H 20",
                            mark: "M 9.6 12 H 14.4 M 12.1 9.5 L 14.6 12 L 12.1 14.5")
        case .key:
            return GlyphArt(back: "O 8 8 5.5",
                            spot: "O 7 7 1.7",
                            line: "= O 7 7 1.7 M 11.9 11.9 L 21.2 21.2 M 17.4 17.4 L 20 14.8 M 14.6 14.6 L 16.6 12.6")
        case .palette:
            return GlyphArt(back: "M 12 2.7 C 6.5 2.7 2.5 6.6 2.5 12 C 2.5 17.4 6.6 21.3 11.6 21.3 C 13.6 21.3 14.2 20 13.8 18.6 C 13.4 17.2 14.1 16 15.8 16 H 18 C 20.3 16 21.5 14.4 21.5 12 C 21.5 6.7 17.4 2.7 12 2.7 Z",
                            spot: "O 7 12.3 1.5 O 9.3 7.6 1.5 O 14.5 7 1.5 O 17.7 11.1 1.5",
                            line: "=")
        case .text:
            return GlyphArt(back: "O 17.2 14.9 3.7",
                            line: "= M 20.9 11 V 18.8",
                            mark: "M 2.6 18.7 L 7.4 5.2 L 12.2 18.7 M 4.2 14.2 H 10.6")
        case .coin:
            return GlyphArt(back: "O 12 12 9.2",
                            line: "= U 12 12 6.9 192 250 U 12 12 6.9 12 70",
                            mark: "M 14.6 9.2 C 14.1 8.2 13.2 7.7 12 7.7 C 10.4 7.7 9.4 8.5 9.4 9.7 C 9.4 12.5 14.7 11.3 14.7 14.2 C 14.7 15.5 13.6 16.3 12 16.3 C 10.6 16.3 9.6 15.7 9.1 14.6 M 12 6.3 V 17.7")
        case .model:
            return GlyphArt(back: "R 5.2 5.2 13.6 13.6 2.8",
                            spot: "M 12 7.7 L 13.3 10.7 L 16.3 12 L 13.3 13.3 L 12 16.3 L 10.7 13.3 L 7.7 12 L 10.7 10.7 Z",
                            line: "= M 9 5.2 V 2.6 M 15 5.2 V 2.6 M 9 21.4 V 18.8 M 15 21.4 V 18.8 M 5.2 9 H 2.6 M 5.2 15 H 2.6 M 21.4 9 H 18.8 M 21.4 15 H 18.8")
        case .trash:
            return GlyphArt(back: "M 5.6 7 H 18.4 L 17.4 19.6 C 17.3 20.7 16.5 21.4 15.5 21.4 H 8.5 C 7.5 21.4 6.7 20.7 6.6 19.6 Z",
                            line: "= M 3.4 7 H 20.6 M 8.9 7 V 4.7 C 8.9 3.5 9.7 2.6 10.8 2.6 H 13.2 C 14.3 2.6 15.1 3.5 15.1 4.7 V 7 M 9.9 11 L 10.3 17.5 M 14.1 11 L 13.7 17.5")
        case .outcome:
            return GlyphArt(back: "M 1.9 20.9 L 9.6 8.6 L 13.1 14.2 L 15.2 11.3 L 22.1 20.9 Z",
                            spot: "M 9.6 2.2 L 14.8 4.2 L 9.6 6.2 Z",
                            line: "= M 9.6 8.6 V 2.2 L 14.8 4.2 L 9.6 6.2 M 6.9 13 L 8.8 14.5 L 10.2 13 L 12 14.4")
        case .target:
            return GlyphArt(back: "O 11.2 12.8 8.8",
                            spot: "O 11.2 12.8 4.8",
                            line: "= O 11.2 12.8 4.8",
                            mark: "M 11.2 12.8 L 19.4 4.6 M 17.2 2.7 L 17.3 6.7 L 21.3 6.8")
        case .spark:
            return GlyphArt(back: "M 10.2 3.6 Q 11.5 11.2 19 12.6 Q 11.5 14 10.2 21.6 Q 8.9 14 1.4 12.6 Q 8.9 11.2 10.2 3.6 Z",
                            spot: "M 18.6 1.9 Q 19.2 5 22.2 5.6 Q 19.2 6.2 18.6 9.3 Q 18 6.2 15 5.6 Q 18 5 18.6 1.9 Z",
                            line: "= M 18.6 1.9 Q 19.2 5 22.2 5.6 Q 19.2 6.2 18.6 9.3 Q 18 6.2 15 5.6 Q 18 5 18.6 1.9 Z")
        case .play:
            return GlyphArt(back: "O 12 12 9.2",
                            spot: "M 9.7 7.6 L 16.9 12 L 9.7 16.4 Z",
                            line: "= M 9.7 7.6 L 16.9 12 L 9.7 16.4 Z")
        case .pause:
            return GlyphArt(back: "O 12 12 9.2", line: "=", mark: "M 9.5 8.2 V 15.8 M 14.5 8.2 V 15.8")
        case .share:
            return GlyphArt(back: "M 7.4 9.2 H 6.3 C 5.1 9.2 4.4 9.9 4.4 11.1 V 19.3 C 4.4 20.5 5.1 21.2 6.3 21.2 H 17.7 C 18.9 21.2 19.6 20.5 19.6 19.3 V 11.1 C 19.6 9.9 18.9 9.2 17.7 9.2 H 16.6",
                            line: "=",
                            mark: "M 12 14.6 V 2.8 M 8.2 6.5 L 12 2.7 L 15.8 6.5")
        case .report:
            return GlyphArt(back: "R 4.2 2.6 15.6 18.8 2.2",
                            spot: "R 7.4 13.6 2.3 4.6 0.6 R 10.9 11 2.3 7.2 0.6 R 14.4 8.4 2.3 9.8 0.6",
                            line: "= M 7.4 6.2 H 12.4 M 7.4 9.2 H 10")
        case .camera:
            return GlyphArt(back: "M 4.7 6.9 H 7.3 L 9 4 H 15 L 16.7 6.9 H 19.3 C 20.4 6.9 21.2 7.7 21.2 8.8 V 18.1 C 21.2 19.2 20.4 20 19.3 20 H 4.7 C 3.6 20 2.8 19.2 2.8 18.1 V 8.8 C 2.8 7.7 3.6 6.9 4.7 6.9 Z",
                            spot: "O 12 13.3 2.4",
                            line: "= O 12 13.3 4.4 M 17.7 9.9 H 18.3")
        case .concept:
            return GlyphArt(back: "M 12 2.4 C 7.9 2.4 5 5.4 5 9.2 C 5 11.8 6.3 13.4 7.6 14.7 C 8.5 15.6 8.9 16.4 8.9 17.5 H 15.1 C 15.1 16.4 15.5 15.6 16.4 14.7 C 17.7 13.4 19 11.8 19 9.2 C 19 5.4 16.1 2.4 12 2.4 Z",
                            spot: "M 9.3 19.4 H 14.7 C 14.7 21 13.6 22 12 22 C 10.4 22 9.3 21 9.3 19.4 Z",
                            line: "= M 9.3 19.4 H 14.7 C 14.7 21 13.6 22 12 22 C 10.4 22 9.3 21 9.3 19.4 Z M 12 17.3 V 11.8 M 9.7 9.6 L 12 11.8 L 14.3 9.6")
        case .star:
            return GlyphArt(back: "M 12 2.4 L 14.6 8.9 L 21.5 9.3 L 16.1 13.7 L 17.9 20.4 L 12 16.7 L 6.1 20.4 L 7.9 13.7 L 2.5 9.3 L 9.4 8.9 Z",
                            line: "=")
        }
    }
}

/// One layer of an icon, scaled from the 24-point grid to its frame.
struct ArtShape: Shape {
    let art: Path

    nonisolated func path(in rect: CGRect) -> Path {
        let scale: CGFloat = min(rect.width, rect.height) / 24
        let x: CGFloat = rect.midX - 12 * scale
        let y: CGFloat = rect.midY - 12 * scale
        return art.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y))
    }
}

/// An icon at text size: fine lines over a soft second layer, in the accent colour or the one given.
struct GlyphView: View {
    @Environment(\.theme) private var t
    private let glyph: Glyph
    private let size: CGFloat
    private let tint: Color?

    init(_ glyph: Glyph, size: CGFloat = 24, tint: Color? = nil) {
        self.glyph = glyph
        self.size = size
        self.tint = tint
    }

    var body: some View {
        let art = GlyphArt.of(glyph)
        let color: Color = tint ?? t.accent
        let unit: CGFloat = size / 24
        ZStack {
            ArtShape(art: art.back).fill(color.opacity(t.isDark ? 0.20 : 0.14))
            ArtShape(art: art.spot).fill(color.opacity(0.55))
            ArtShape(art: art.line).stroke(color, style: GlyphView.pen(1.45 * unit))
            ArtShape(art: art.mark).stroke(color, style: GlyphView.pen(2.05 * unit))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    nonisolated static func pen(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }
}

/// An icon as a little picture for large use: a lit object on a plate, with a shadow under it, a sheen on it and
/// engraved lines. The flat themes (black and white, Kindle) get a pen drawing with hatching instead.
struct HeroGlyph: View {
    @Environment(\.theme) private var t
    private let glyph: Glyph
    private let size: CGFloat

    init(_ glyph: Glyph, size: CGFloat = 96) {
        self.glyph = glyph
        self.size = size
    }

    var body: some View {
        Group {
            if t.flat { InkPicture(art: GlyphArt.of(glyph), size: size) } else { LitPicture(art: GlyphArt.of(glyph), size: size) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct LitPicture: View {
    @Environment(\.theme) private var t
    let art: GlyphArt
    let size: CGFloat

    private func mixed(_ hex: String, _ other: String, _ share: Double) -> Color {
        let a = RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        let b = RGB(hex: other) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        return Color(a.mix(b, share))
    }

    var body: some View {
        let p = t.palette
        let side: CGFloat = size * 0.64
        let unit: CGFloat = side / 24
        let bright = mixed(p.accent, "#FFFFFF", t.isDark ? 0.52 : 0.30)
        let deep = mixed(p.accent, "#000000", t.isDark ? 0.22 : 0.16)
        let ink: Color = t.isDark ? mixed(p.onAccent, "#000000", 0.2) : Color.white
        let rim: Color = t.isDark ? mixed(p.accent, "#FFFFFF", 0.35) : t.accent
        ZStack {
            plate
            ZStack {
                // Under the object: what stands out beyond its body, in light tones.
                ArtShape(art: art.spot).fill(LinearGradient(colors: [mixed(p.accent2, "#FFFFFF", 0.25), t.accent2], startPoint: .top, endPoint: .bottom))
                ArtShape(art: art.line).stroke(rim, style: GlyphView.pen(1.5 * unit))
                // The body, lit from above.
                ArtShape(art: art.back)
                    .fill(LinearGradient(colors: [bright, t.accent, deep], startPoint: UnitPoint(x: 0.2, y: 0.05), endPoint: UnitPoint(x: 0.75, y: 1)))
                ArtShape(art: art.back)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.5)))
                // On the body: the same details, engraved.
                ArtShape(art: art.spot).fill(ink.opacity(0.82)).clipShape(ArtShape(art: art.back))
                ArtShape(art: art.line).stroke(ink.opacity(0.62), style: GlyphView.pen(1.0 * unit)).clipShape(ArtShape(art: art.back))
                // The mark: a bright stroke in a dark groove, readable on the body and beside it.
                ArtShape(art: art.mark).stroke(t.isDark ? ink : deep, style: GlyphView.pen(3.7 * unit))
                ArtShape(art: art.mark).stroke(t.isDark ? mixed(p.title, "#FFFFFF", 0.5) : Color.white, style: GlyphView.pen(2.1 * unit))
            }
            .frame(width: side, height: side)
            .compositingGroup()
            .shadow(color: .black.opacity(t.isDark ? 0.55 : 0.24), radius: size * 0.05, y: size * 0.045)
        }
    }

    private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        let p = t.palette
        let top = mixed(p.raised, "#FFFFFF", t.isDark ? 0.10 : 0.70)
        let bottom = mixed(p.raised, p.bg, t.isDark ? 0.55 : 0.10)
        return ZStack {
            shape.fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.fill(RadialGradient(colors: [t.accent.opacity(t.isDark ? 0.30 : 0.16), t.accent.opacity(0)],
                                      center: UnitPoint(x: 0.5, y: 0.36), startRadius: 0, endRadius: size * 0.62))
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(t.isDark ? 0.30 : 0.95), Color.white.opacity(t.isDark ? 0.03 : 0.25)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: max(1, size * 0.011))
        }
        .shadow(color: .black.opacity(t.isDark ? 0.45 : 0.14), radius: size * 0.07, y: size * 0.05)
    }
}

/// The pen drawing for the flat themes.
private struct InkPicture: View {
    @Environment(\.theme) private var t
    let art: GlyphArt
    let size: CGFloat

    var body: some View {
        let side: CGFloat = size * 0.80
        let unit: CGFloat = side / 24
        ZStack {
            ArtShape(art: art.back).fill(t.isDark ? t.raised : t.surface)
            Hatching(step: 1.05)
                .stroke(t.text.opacity(t.isDark ? 0.26 : 0.30), style: StrokeStyle(lineWidth: 0.34 * unit, lineCap: .round))
                .mask(LinearGradient(colors: [Color.black.opacity(0), Color.black], startPoint: UnitPoint(x: 0.25, y: 0.2), endPoint: .bottomTrailing))
                .clipShape(ArtShape(art: art.back))
            ArtShape(art: art.spot).fill(t.text)
            ArtShape(art: art.line).stroke(t.text, style: GlyphView.pen(1.15 * unit))
            ArtShape(art: art.mark).stroke(t.isDark ? t.bg : t.surface, style: GlyphView.pen(4.0 * unit))
            ArtShape(art: art.mark).stroke(t.title, style: GlyphView.pen(2.2 * unit))
        }
        .frame(width: side, height: side)
    }
}

/// Fine parallel strokes, as an engraver shades a drawing. `step` is their distance on the 24-point grid.
private struct Hatching: Shape {
    let step: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var p = Path()
        let gap: CGFloat = max(1, step * min(rect.width, rect.height) / 24)
        var x: CGFloat = rect.minX - rect.height
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += gap
        }
        return p
    }
}

extension Glyph {
    /// The icon as a template picture for the tab bar, which tints it: lines only, or with its body when selected.
    func tabImage(selected: Bool) -> UIImage {
        let side: CGFloat = 27
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let art = GlyphArt.of(self)
        let area = CGRect(x: 0.5, y: 0.5, width: side - 1, height: side - 1)
        let unit: CGFloat = area.width / 24
        let picture = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let c = context.cgContext
            c.setLineCap(.round)
            c.setLineJoin(.round)
            func fill(_ path: Path, _ alpha: CGFloat) {
                c.addPath(ArtShape(art: path).path(in: area).cgPath)
                c.setFillColor(UIColor.black.withAlphaComponent(alpha).cgColor)
                c.fillPath()
            }
            func stroke(_ path: Path, _ width: CGFloat) {
                c.addPath(ArtShape(art: path).path(in: area).cgPath)
                c.setStrokeColor(UIColor.black.cgColor)
                c.setLineWidth(width * unit)
                c.strokePath()
            }
            if selected { fill(art.back, 0.30) }
            fill(art.spot, selected ? 0.85 : 0.35)
            stroke(art.line, selected ? 1.7 : 1.5)
            stroke(art.mark, selected ? 2.4 : 2.0)
        }
        return picture.withRenderingMode(.alwaysTemplate)
    }
}
