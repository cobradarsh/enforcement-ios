import SwiftUI

/// Every icon at both sizes on one page, to look over the artwork (opened through a test hook only).
struct IconGallery: View {
    @Environment(\.theme) private var t
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(Glyph.allCases, id: \.self) { g in
                    VStack(spacing: 8) {
                        HeroGlyph(g, size: 96)
                        HStack(spacing: 8) {
                            GlyphView(g, size: 28)
                            Image(uiImage: g.tabImage(selected: true)).foregroundColor(t.accent)
                            Image(uiImage: g.tabImage(selected: false)).foregroundColor(t.soft)
                        }
                        Text(g.rawValue).font(Fonts.label(11)).foregroundColor(t.soft)
                    }
                }
            }
            .padding(16)
        }
        .screen()
    }
}
