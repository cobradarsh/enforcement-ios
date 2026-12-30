import Foundation

// Only for tests/run_native.sh while App/Core/Books has no HTML reader of its own.
enum HTMLText {
    struct Result { var paragraphs: [RawParagraph]; var title: String; var images: [String] }

    static func read(_ bytes: [UInt8]) -> Result {
        let html = String(decoding: bytes, as: UTF8.self)
        func between(_ a: String, _ b: String) -> [String] {
            html.components(separatedBy: a).dropFirst().compactMap { $0.components(separatedBy: b).first }
        }
        let paragraphs = between("<h1>", "</h1>").map { RawParagraph($0, heading: 1) } + between("<p>", "</p>").map { RawParagraph($0) }
        return Result(paragraphs: paragraphs, title: between("<title>", "</title>").first ?? "", images: [])
    }
}
