import ImageIO
import SwiftUI
import UIKit

extension Color {
    init(hex: String) {
        let c = RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }

    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let c = RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        self.init(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
    }
}

/// The colours of the screens, from the chosen reading theme.
struct Theme: Equatable {
    let palette: Palette
    let bg: Color
    let surface: Color
    let raised: Color
    let line: Color
    /// Large titles (pure white in the OLED theme, else the same tone as the text).
    let title: Color
    let text: Color
    /// Secondary text.
    let soft: Color
    let accent: Color
    let onAccent: Color
    let accent2: Color
    let good: Color
    let warn: Color
    let bad: Color
    let isDark: Bool
    let flat: Bool
    let serif: Bool
    let uiBG: UIColor
    let uiText: UIColor
    let uiAccent: UIColor

    init(_ palette: Palette) {
        self.palette = palette
        bg = Color(hex: palette.bg)
        surface = Color(hex: palette.surface)
        raised = Color(hex: palette.raised)
        line = Color(hex: palette.line)
        title = Color(hex: palette.title)
        text = Color(hex: palette.text)
        soft = Color(hex: palette.soft)
        accent = Color(hex: palette.accent)
        onAccent = Color(hex: palette.onAccent)
        accent2 = Color(hex: palette.accent2)
        good = Color(hex: palette.good)
        warn = Color(hex: palette.warn)
        bad = Color(hex: palette.bad)
        isDark = palette.isDark
        flat = palette.flat
        serif = palette.serif
        uiBG = UIColor(hex: palette.bg)
        uiText = UIColor(hex: palette.text)
        uiAccent = UIColor(hex: palette.accent)
    }

    var scheme: ColorScheme { isDark ? .dark : .light }

    /// The theme in use, for code outside a view (fonts, pictures of icons). Set it before changing the
    /// environment's theme.
    nonisolated(unsafe) static var current = Theme(Palette.named(Palette.defaultID))

    static func == (l: Theme, r: Theme) -> Bool { l.palette.id == r.palette.id }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(Palette.named(Palette.defaultID))
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Type sizes that follow the phone's text size. Titles and quotes are set in New York, the system serif; the
/// Kindle theme sets everything in it.
enum Fonts {
    static func scaled(_ size: CGFloat) -> CGFloat {
        let wanted = UIFontMetrics.default.scaledValue(for: size)
        return min(max(wanted, size * 0.85), size * 1.4)
    }

    private static var design: Font.Design { Theme.current.serif ? .serif : .default }

    static func title(_ size: CGFloat = 28) -> Font { .system(size: scaled(size), weight: .semibold, design: .serif) }
    static func heading(_ size: CGFloat = 19) -> Font { .system(size: scaled(size), weight: .semibold, design: design) }
    static func body(_ size: CGFloat = 16) -> Font { .system(size: scaled(size), weight: .regular, design: design) }
    static func strong(_ size: CGFloat = 16) -> Font { .system(size: scaled(size), weight: .semibold, design: design) }
    static func label(_ size: CGFloat = 13) -> Font { .system(size: scaled(size), weight: .medium, design: design) }
    static func quote(_ size: CGFloat = 16) -> Font { Font.system(size: scaled(size), weight: .regular, design: .serif).italic() }
}

/// Corner sizes. The iPhone 18 build follows the rounder shapes of iOS 26 and later.
enum Corner {
    #if IOS27
    static let card: CGFloat = 24
    static let control: CGFloat = 18
    #else
    static let card: CGFloat = 20
    static let control: CGFloat = 14
    #endif
}

/// The background of every screen: the page colour, with a faint light in two corners unless the theme is flat.
struct Backdrop: View {
    @Environment(\.theme) private var t

    var body: some View {
        GeometryReader { g in
            let reach: CGFloat = max(g.size.width, 380) * 1.1
            let strength: Double = t.isDark ? 0.10 : 0.07
            ZStack {
                t.bg
                if !t.flat {
                    RadialGradient(colors: [t.accent.opacity(strength), t.accent.opacity(0)],
                                   center: UnitPoint(x: 0.06, y: 0.0), startRadius: 0, endRadius: reach)
                    RadialGradient(colors: [t.accent2.opacity(strength), t.accent2.opacity(0)],
                                   center: UnitPoint(x: 1.0, y: 0.95), startRadius: 0, endRadius: reach)
                }
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// The theme's page behind a whole screen and, before iOS 26, solid bars in the same colour.
    func screen() -> some View { modifier(ScreenStyle()) }

    /// A card, as wide as the screen allows.
    func card(padding: CGFloat = 16) -> some View { modifier(CardStyle(padding: padding, tint: nil)) }

    /// A card with a breath of colour (a warning, a highlight).
    func card(padding: CGFloat = 16, tint: Color) -> some View { modifier(CardStyle(padding: padding, tint: tint)) }

    /// A control or message that floats over the page: Liquid Glass on iOS 26 and later, else a plain surface.
    func floating(_ radius: CGFloat = 22) -> some View {
        modifier(FloatingStyle(shape: RoundedRectangle(cornerRadius: radius, style: .continuous)))
    }

    func floating<S: InsettableShape>(in shape: S) -> some View { modifier(FloatingStyle(shape: shape)) }

    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

struct ScreenStyle: ViewModifier {
    @Environment(\.theme) private var t

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background(Backdrop())
                .scrollContentBackground(.hidden)
        } else {
            content
                .background(Backdrop())
                .scrollContentBackground(.hidden)
                .toolbarBackground(t.bg.opacity(0.96), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(t.bg, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        }
    }
}

struct CardStyle: ViewModifier {
    @Environment(\.theme) private var t
    let padding: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Corner.card, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(t.surface)
                    if let c = tint { shape.fill(c.opacity(t.flat ? 0.07 : 0.12)) }
                }
            }
            .overlay(shape.strokeBorder(edge, lineWidth: 1))
            .shadow(color: .black.opacity(shade), radius: 10, y: 4)
    }

    /// Lit from above on the soft themes; a plain hairline on the flat ones.
    private var edge: LinearGradient {
        let top: Color = t.flat || !t.isDark ? t.line : t.text.opacity(0.16)
        let bottom: Color = t.flat || !t.isDark ? t.line : t.text.opacity(0.05)
        return LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
    }

    private var shade: Double {
        if t.flat { return 0 }
        return t.isDark ? 0.22 : 0.05
    }
}

struct FloatingStyle<S: InsettableShape>: ViewModifier {
    @Environment(\.theme) private var t
    let shape: S

    @ViewBuilder
    func body(content: Content) -> some View {
        #if IOS27
        if t.flat {
            plain(content)
        } else {
            content.glassEffect(.regular.interactive(), in: shape)
        }
        #else
        plain(content)
        #endif
    }

    private func plain(_ content: Content) -> some View {
        content
            .background(shape.fill(t.raised))
            .overlay(shape.strokeBorder(t.line, lineWidth: 1))
            .shadow(color: .black.opacity(t.flat ? 0 : 0.18), radius: 10, y: 4)
    }
}

/// What stands behind the main button at the bottom of a sheet: the list fades out above it and never shows through.
struct BottomBar: View {
    @Environment(\.theme) private var t

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [t.bg.opacity(0), t.bg], startPoint: .top, endPoint: .bottom).frame(height: 24)
            t.bg
        }
        .padding(.top, -24)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }
}

// MARK: Buttons

/// The main call to action, in the accent colour.
struct MainButton: ButtonStyle {
    var wide: Bool = true

    func makeBody(configuration: Configuration) -> some View { MainLabel(configuration: configuration, wide: wide) }

    private struct MainLabel: View {
        @Environment(\.theme) private var t
        @Environment(\.isEnabled) private var enabled
        let configuration: ButtonStyleConfiguration
        let wide: Bool

        var body: some View {
            let glow: Double = t.flat || !enabled ? 0 : (t.isDark ? 0.28 : 0.18)
            configuration.label
                .font(Fonts.strong(17))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(t.onAccent)
                .padding(.horizontal, 22)
                .padding(.vertical, 15)
                .frame(maxWidth: wide ? .infinity : nil)
                .background(Capsule().fill(t.accent))
                .shadow(color: t.accent.opacity(glow), radius: 12, y: 5)
                .opacity(enabled ? 1 : 0.4)
                .modifier(PressEffect(pressed: configuration.isPressed))
        }
    }
}

/// A second choice beside the main button.
struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuietLabel(configuration: configuration) }

    private struct QuietLabel: View {
        @Environment(\.theme) private var t
        @Environment(\.isEnabled) private var enabled
        let configuration: ButtonStyleConfiguration

        var body: some View {
            configuration.label
                .font(Fonts.strong(15))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(t.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Capsule().fill(t.raised))
                .overlay(Capsule().strokeBorder(t.line, lineWidth: 1))
                .opacity(enabled ? 1 : 0.45)
                .modifier(PressEffect(pressed: configuration.isPressed))
        }
    }
}

/// A whole card or row that can be tapped.
struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .modifier(PressEffect(pressed: configuration.isPressed))
    }
}

struct PressEffect: ViewModifier {
    let pressed: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.975 : 1)
            .opacity(pressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.15), value: pressed)
    }
}

// MARK: Small pieces

/// A chip that can be picked.
struct Chip: View {
    @Environment(\.theme) private var t
    let text: String
    let on: Bool
    let action: () -> Void

    init(text: String, on: Bool, action: @escaping () -> Void) {
        self.text = text
        self.on = on
        self.action = action
    }

    var body: some View {
        Button(action: { Haptic.tap(); action() }) {
            Text(text)
                .font(Fonts.strong(14))
                .lineLimit(1)
                .foregroundColor(on ? t.onAccent : t.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Capsule().fill(on ? t.accent : t.raised))
                .overlay(Capsule().strokeBorder(on ? Color.clear : t.line, lineWidth: 1))
        }
        .buttonStyle(RowButton())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A small rounded label.
struct Tag: View {
    @Environment(\.theme) private var t
    private let text: String
    private let tint: Color?

    init(_ text: String, tint: Color? = nil) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(Fonts.strong(12))
            .lineLimit(1)
            .foregroundColor(tint ?? t.soft)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill((tint ?? t.text).opacity(0.10)))
    }
}

/// A heading over a group of cards, with its icon.
struct SectionTitle: View {
    @Environment(\.theme) private var t
    private let text: String
    private let glyph: Glyph?

    init(_ text: String, glyph: Glyph? = nil) {
        self.text = text
        self.glyph = glyph
    }

    var body: some View {
        HStack(spacing: 10) {
            if let g = glyph { GlyphView(g, size: 24) }
            Text(text)
                .font(Fonts.title(21))
                .foregroundColor(t.title)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)
    }
}

/// How far something has come, from 0 to 1.
struct Bar: View {
    @Environment(\.theme) private var t
    let value: Double

    init(value: Double) { self.value = value }

    var body: some View {
        GeometryReader { g in
            let share: Double = min(max(value, 0), 1)
            let width: CGFloat = max(g.size.width * CGFloat(share), share > 0 ? 6 : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(t.text.opacity(0.12))
                Capsule().fill(t.accent).frame(width: width)
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.4), value: value)
        .accessibilityValue("\(Int((min(max(value, 0), 1) * 100).rounded())) percent")
    }
}

/// A share from 0 to 1 as a ring, with the percentage inside and a word under it.
struct ScoreRing: View {
    @Environment(\.theme) private var t
    let value: Double
    let size: CGFloat
    let label: String

    init(value: Double, size: CGFloat = 92, label: String) {
        self.value = value
        self.size = size
        self.label = label
    }

    var body: some View {
        let share: Double = min(max(value, 0), 1)
        let width: CGFloat = size * 0.09
        ZStack {
            Circle().stroke(t.text.opacity(0.12), lineWidth: width)
            Circle()
                .trim(from: 0, to: CGFloat(share))
                .stroke(t.accent, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text("\(Int((share * 100).rounded()))%")
                    .font(.system(size: size * 0.25, weight: .bold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundColor(t.title)
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: max(size * 0.115, 10), weight: .medium))
                        .foregroundColor(t.soft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .padding(.horizontal, width * 1.6)
        }
        .padding(width / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }
}

/// Wraps chips onto as many rows as they need.
struct Flow: Layout {
    var spacing: CGFloat = 8

    init(spacing: CGFloat = 8) { self.spacing = spacing }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 10_000
        let r = rows(width, subviews)
        return CGSize(width: proposal.width ?? r.size.width, height: r.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = rows(bounds.width, subviews)
        for (i, s) in subviews.enumerated() {
            let f = r.frames[i]
            s.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(width: f.width, height: f.height))
        }
    }
}

/// A message that something went wrong, with a way to try again.
struct ErrorCard: View {
    @Environment(\.theme) private var t
    let text: String
    let retry: (() -> Void)?

    init(text: String, retry: (() -> Void)? = nil) {
        self.text = text
        self.retry = retry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(t.bad)
                Text(text).font(Fonts.body(15)).foregroundColor(t.text).fixedSize(horizontal: false, vertical: true)
            }
            if let r = retry {
                Button(action: r) { Label("Try again", systemImage: "arrow.clockwise") }
                    .buttonStyle(QuietButton())
            }
        }
        .card(padding: 14, tint: t.bad)
    }
}

/// A friendly empty screen.
struct EmptyState: View {
    @Environment(\.theme) private var t
    let glyph: Glyph
    let title: String
    let text: String
    let button: String?
    let action: (() -> Void)?

    init(glyph: Glyph, title: String, text: String, button: String? = nil, action: (() -> Void)? = nil) {
        self.glyph = glyph
        self.title = title
        self.text = text
        self.button = button
        self.action = action
    }

    var body: some View {
        VStack(spacing: 14) {
            HeroGlyph(glyph, size: 112)
            Text(title)
                .font(Fonts.title(23))
                .foregroundColor(t.title)
                .multilineTextAlignment(.center)
            Text(text)
                .font(Fonts.body(16))
                .foregroundColor(t.soft)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if let b = button, let a = action {
                Button(b, action: a).buttonStyle(MainButton(wide: false)).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }
}

struct ToastView: View {
    @Environment(\.theme) private var t
    let text: String

    init(text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Fonts.strong(15))
            .foregroundColor(t.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .floating(in: Capsule())
            .padding(.horizontal, 24)
    }
}

/// A bullet list.
struct Bullets: View {
    @Environment(\.theme) private var t
    private let items: [String]

    init(_ items: [String]) { self.items = items }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(t.accent).frame(width: 5, height: 5).offset(y: -3)
                    Text(s)
                        .font(Fonts.body(16))
                        .foregroundColor(t.text)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Three dots that breathe while something is being worked on.
struct Dots: View {
    @Environment(\.theme) private var t

    init() {}

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(t.accent).frame(width: 7, height: 7).opacity(Dots.glow(time, i))
                }
            }
        }
        .accessibilityLabel("Working")
    }

    nonisolated static func glow(_ time: Double, _ index: Int) -> Double {
        let phase: Double = time * 2.6 - Double(index) * 0.6
        return 0.35 + 0.65 * abs(sin(phase))
    }
}

// MARK: Pictures from the app's own files

/// Loads the picture for one StoredImage. It is started from the view's body, not from `.task` or `.onAppear`:
/// iOS 16 does not tell a view that it appeared when it goes on screen in the same moment as a switch of tabs,
/// and the picture then never comes.
final class StoredImageLoader: ObservableObject {
    @Published private var arrivals = 0
    private var key = ""
    private var held: UIImage?

    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()

    /// The picture if it is here already; else it is fetched in the background and the view is told when it came.
    func picture(_ url: URL, pixels: Int, version: Int) -> UIImage? {
        let k = "\(url.path)#\(pixels)#\(version)"
        if k == key { return held }
        key = k
        held = StoredImageLoader.cache.object(forKey: k as NSString)
        if held != nil { return held }
        Task { @MainActor in
            let img = await Task.detached(priority: .userInitiated) { StoredImageLoader.read(url, pixels: pixels) }.value
            guard self.key == k, let i = img else { return }
            let bytes: CGFloat = i.size.width * i.scale * i.size.height * i.scale * 4
            StoredImageLoader.cache.setObject(i, forKey: k as NSString, cost: Int(bytes))
            self.held = i
            self.arrivals += 1
        }
        return nil
    }

    /// The picture no larger than needed: a cover or a scan can be many megapixels.
    nonisolated static func read(_ url: URL, pixels: Int) -> UIImage? {
        let open = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, open) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: pixels] as [CFString: Any] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A picture from the app's files at the size it is shown (`side` is the longer edge in points). It fits its frame;
/// give it a frame and clip it where it is used. Until it is there (or when there is none) a quiet tile stands in.
struct StoredImage: View {
    @Environment(\.theme) private var t
    @Environment(\.displayScale) private var scale
    let url: URL
    let side: CGFloat
    var fill = false

    @StateObject private var loader = StoredImageLoader()
    @State private var version = 0

    init(url: URL, side: CGFloat, fill: Bool = false) {
        self.url = url
        self.side = side
        self.fill = fill
    }

    /// Posted (with the URL as object) when a picture was replaced under the same name.
    static let changed = Notification.Name("enforcement.storedImageChanged")

    var body: some View {
        let pixels = Int((side * max(scale, 2)).rounded())
        let shown = loader.picture(url, pixels: pixels, version: version)
        ZStack {
            if let img = shown {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Rectangle().fill(t.text.opacity(0.06))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: StoredImage.changed)) { note in
            if (note.object as? URL) == url { version += 1 }
        }
    }
}
