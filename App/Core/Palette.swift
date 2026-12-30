import Foundation

/// The app's reading themes. Colours are kept quiet on purpose: soft light or warm dark pages, text that stands out
/// without glaring, and one calm accent. The contrast of each is checked in the tests (`worstContrast`).
struct Palette: Identifiable, Equatable {
    let id: String
    let name: String
    let mood: String
    let isDark: Bool
    let bg: String
    /// Cards.
    let surface: String
    /// Buttons and fields on a card.
    let raised: String
    let line: String
    /// Large titles; the same as `text` except where a theme wants them brighter.
    let title: String
    let text: String
    /// Secondary text.
    let soft: String
    let accent: String
    let onAccent: String
    let accent2: String
    let good: String
    let warn: String
    let bad: String
    /// No glows and no glass: plain surfaces, like paper or a switched-off screen.
    let flat: Bool
    /// Serif type in the whole app.
    let serif: Bool

    static let all: [Palette] = [
        Palette(id: "night", name: "Night", mood: "Warm charcoal & gold", isDark: true,
                bg: "#17140F", surface: "#211D17", raised: "#2D2820", line: "#3B352B",
                title: "#F2E9D8", text: "#E6DCC8", soft: "#ADA28F",
                accent: "#D9B36C", onAccent: "#1B160D", accent2: "#93AB9D",
                good: "#9BBF8A", warn: "#E3B765", bad: "#E59482", flat: false, serif: false),
        Palette(id: "oled", name: "OLED", mood: "Black & white", isDark: true,
                bg: "#000000", surface: "#0D0D0D", raised: "#1B1B1B", line: "#2B2B2B",
                title: "#FFFFFF", text: "#E6E6E6", soft: "#A8A8A8",
                accent: "#FFFFFF", onAccent: "#000000", accent2: "#BDBDBD",
                good: "#DCDCDC", warn: "#C6C6C6", bad: "#F5F5F5", flat: true, serif: false),
        Palette(id: "kindle", name: "Kindle", mood: "Paper & ink", isDark: false,
                bg: "#F3EEE1", surface: "#FAF6EC", raised: "#E8E1D0", line: "#D3CAB6",
                title: "#26221B", text: "#26221B", soft: "#5F584B",
                accent: "#2B261E", onAccent: "#F9F5EA", accent2: "#6A6253",
                good: "#3F3A30", warn: "#5A5344", bad: "#26221B", flat: true, serif: true),
        Palette(id: "paper", name: "Paper", mood: "Clean light & teal", isDark: false,
                bg: "#FAF9F6", surface: "#FFFFFF", raised: "#EFEDE8", line: "#E0DDD6",
                title: "#23262A", text: "#2E3135", soft: "#63676D",
                accent: "#12595C", onAccent: "#FFFFFF", accent2: "#8A5A2B",
                good: "#2F6B3F", warn: "#855700", bad: "#A5352B", flat: false, serif: false),
        Palette(id: "sepia", name: "Sepia", mood: "Old paper & leather", isDark: false,
                bg: "#F4E7CD", surface: "#FBF2DE", raised: "#EADBBC", line: "#D9C8A3",
                title: "#33250F", text: "#3B2C1A", soft: "#6B573E",
                accent: "#7A4A1E", onAccent: "#FFF6E4", accent2: "#5A6737",
                good: "#4A5E2E", warn: "#7F5000", bad: "#96392A", flat: false, serif: false),
        Palette(id: "sage", name: "Sage", mood: "Soft green, easy on the eyes", isDark: false,
                bg: "#E5ECDF", surface: "#F0F5EB", raised: "#D5DFCD", line: "#C3CFB9",
                title: "#1E2924", text: "#24302A", soft: "#4F5E4E",
                accent: "#2F5D45", onAccent: "#F4F8F0", accent2: "#75562A",
                good: "#2F5D3C", warn: "#724F00", bad: "#94382C", flat: false, serif: false),
        Palette(id: "slate", name: "Slate", mood: "Cool dusk & soft blue", isDark: true,
                bg: "#12171E", surface: "#1A212B", raised: "#252E3A", line: "#333E4C",
                title: "#E8EDF3", text: "#D9E0E8", soft: "#9BA8B6",
                accent: "#8FB4DE", onAccent: "#0E1722", accent2: "#C5AE88",
                good: "#93BF9F", warn: "#DDB56B", bad: "#E8988E", flat: false, serif: false),
        Palette(id: "ember", name: "Ember", mood: "Very dim, for the last pages of the day", isDark: true,
                bg: "#0E0906", surface: "#160F0A", raised: "#20170F", line: "#302419",
                title: "#E3B67A", text: "#DBAA6A", soft: "#AB8453",
                accent: "#E39149", onAccent: "#140C05", accent2: "#BE7452",
                good: "#B9A35A", warn: "#E3A549", bad: "#E67D55", flat: false, serif: false),
    ]

    static let defaultID = "night"

    static func named(_ id: String) -> Palette { all.first { $0.id == id } ?? all[0] }

    /// The lowest contrast (WCAG) of everything a screen puts on top of each other: text, secondary text, coloured
    /// words and buttons. 4.5 and above is easy to read.
    var worstContrast: Double {
        let onCards = [soft, accent, accent2, good, warn, bad].map { lowest($0, [bg, surface]) }
        let rest = [textContrast, lowest(soft, [raised]), lowest(onAccent, [accent])]
        return (onCards + rest).min() ?? 0
    }

    /// The lowest contrast of titles and running text on the page, a card or a field. Long reading wants 7 and above.
    var textContrast: Double {
        min(lowest(title, [bg, surface, raised]), lowest(text, [bg, surface, raised]))
    }

    private func lowest(_ front: String, _ backs: [String]) -> Double {
        guard let f = RGB(hex: front) else { return 0 }
        var least = 21.0
        for b in backs {
            guard let c = RGB(hex: b) else { return 0 }
            least = min(least, f.contrast(with: c))
        }
        return least
    }
}
