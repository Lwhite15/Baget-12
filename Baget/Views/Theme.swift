import SwiftUI

/// Deep navy, one solid cyan for actions, and photos that do the talking.
enum Theme {
    static let bg = Color(red: 0.02, green: 0.04, blue: 0.09)
    static let panel = Color(red: 0.05, green: 0.08, blue: 0.15)
    static let ink = Color(red: 0.92, green: 0.95, blue: 1.0)
    static let muted = Color(red: 0.55, green: 0.62, blue: 0.73)
    static let line = Color(red: 0.58, green: 0.75, blue: 1.0).opacity(0.14)
    static let glass = Color(red: 0.58, green: 0.75, blue: 1.0).opacity(0.06)
    static let blue = Color(red: 0.23, green: 0.51, blue: 1.0)
    static let cyan = Color(red: 0.13, green: 0.83, blue: 0.93)
    static let green = Color(red: 0.20, green: 0.90, blue: 0.65)
    static let accent = Color(red: 0.31, green: 0.76, blue: 1.0)
    static let accentInk = Color(red: 0.01, green: 0.07, blue: 0.11)
    static let warn = Color(red: 1.0, green: 0.78, blue: 0.34)
    static let hot = Color(red: 1.0, green: 0.36, blue: 0.49)

    /// Every action, selected pill and progress bar: one flat color.
    static let fill = cyan
    /// Baget's three-color blend. Only for avatars people picked it for; never for buttons.
    static let brandGradient = LinearGradient(colors: [blue, cyan, green], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The lit background behind every screen.
struct LitBackground: View {
    var body: some View {
        ZStack {
            Theme.bg
            // Navy, a touch lighter at the top. No colored glows.
            LinearGradient(colors: [Theme.panel, Theme.bg], startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

struct GlassCard: ViewModifier {
    var highlighted = false
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.glass)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(highlighted ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Theme.line), lineWidth: 1)
            )
    }
}

extension View {
    func glassCard(highlighted: Bool = false) -> some View { modifier(GlassCard(highlighted: highlighted)) }
    func gradientText() -> some View { foregroundStyle(Theme.fill) }
}

extension Font {
    /// Headings: Bricolage Grotesque, the same face as shopbaget.com. Letters it lacks (Korean, Thai...) use the system's.
    static func heading(_ size: CGFloat, relativeTo style: TextStyle = .title) -> Font {
        .custom("BricolageGrotesque-Bold", size: size, relativeTo: style)
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    /// A view, so it can read whether the button is disabled: then it turns grey (like Android), not still bright.
    private struct Look: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(enabled ? Theme.accentInk : Theme.muted)
                .padding(.horizontal, 10).padding(.vertical, 11)
                .frame(maxWidth: .infinity)
                .background(enabled ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Theme.muted.opacity(0.22)),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .opacity(configuration.isPressed ? 0.85 : 1)
        }
    }
}

struct GhostButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Theme.glass, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.line))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Pill: View {
    let text: String
    var selected = false
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? Theme.accentInk : Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background {
                if selected { Capsule().fill(Theme.fill) } else { Capsule().fill(Theme.glass) }
            }
            .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.line))
    }
}

struct Tag: View {
    let text: String
    var tint: Color? = nil
    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint ?? Theme.ink)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill((tint ?? Theme.accent).opacity(tint == nil ? 0.10 : 0.14)))
    }
}

/// Wrapping row of tags.
struct FlowRow<Content: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder var content: () -> Content
    var body: some View {
        FlowLayout(spacing: spacing) { content() }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: width, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

struct Meter: View {
    let value: Double   // 0...1
    var tint: AnyShapeStyle = AnyShapeStyle(Theme.fill)
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.glass.opacity(1.6))
                Capsule().fill(tint).frame(width: max(4, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 6)
    }
}

/// Gradient tile with the maker's initials, standing in for product photos.
struct Plate: View {
    let item: Item
    let label: String
    var live = false
    var height: CGFloat = 120
    var lead = false
    @State private var photo: ProductPhoto?

    private var photoURL: URL? {
        guard let s = item.imageURL, s.hasPrefix("https://") else { return nil }
        return URL(string: s)
    }
    private var radius: CGFloat { compact ? 10 : (lead ? 22 : 18) }
    /// A thumbnail (rows, the Trending line): the photo fills the tile, with no brand, store or initials over it.
    private var compact: Bool { height < 90 }
    /// Big tiles only use a smooth cut-out. Without one, the store's own photo fills a clean white tile.
    private var whitePhoto: UIImage? { height >= 180 ? photo?.onWhite : nil }
    private var onWhite: Bool { whitePhoto != nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            if let photo {
                Image(uiImage: whitePhoto ?? photo.image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: photo.lifted || compact ? 0 : 12, style: .continuous))
                    .shadow(color: photo.lifted && !photo.dark && !onWhite ? .black.opacity(0.45) : .clear, radius: 14, y: 8)
                    .padding(.horizontal, compact ? 3 : (photo.lifted ? 14 : 10))
                    .padding(.top, compact ? 3 : 38)
                    .padding(.bottom, compact ? 3 : 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(item.title)
                    .transition(.opacity)
            }
            if compact && photo == nil {
                // A thumbnail still waiting on (or without) its photo shows the brand's initials, never an empty tile.
                Text(initials).font(.system(size: 18, weight: .heavy)).tracking(-1).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !compact { VStack(alignment: .leading) {
                BrandTag(text: label, live: live, onWhite: onWhite)
                Spacer()
                if photo == nil {
                    Text(initials)
                        .font(.system(size: lead ? 84 : 40, weight: .heavy))
                        .tracking(-2)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(12) }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: photoURL) {
            guard let url = photoURL else { photo = nil; return }
            if let hit = ImageCache.shared.cached(url) { photo = hit; return }
            photo = nil   // never the last item's photo under this one's name while it loads
            let p = await ImageCache.shared.load(url)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { photo = p }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bagetPhotoUpdated)) { note in
            guard let url = note.object as? URL, url == photoURL, let p = ImageCache.shared.cached(url) else { return }
            withAnimation(.easeOut(duration: 0.25)) { photo = p }
        }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if onWhite {
            shape.fill(Color(uiColor: photo?.backdrop ?? .white))
        } else if photo != nil {
            shape.fill(Theme.panel)
            // A dark product gets a soft white spotlight so it stands out; the rest sit on plain navy.
            shape.fill(RadialGradient(colors: [Color.white.opacity(photo?.dark == true ? 0.30 : 0.07), .clear], center: .center, startRadius: 0, endRadius: height * 0.75))
            shape.strokeBorder(Theme.line)
        } else {
            shape.fill(Theme.panel)
            shape.strokeBorder(Theme.line)
        }
    }

    var initials: String { item.brand.split(separator: " ").compactMap { $0.first }.prefix(3).map { String($0) }.joined().uppercased() }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.heading(21, relativeTo: .title3))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyCard: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(28)
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5])))
    }
}

/// Save, then a clear "Saved" check right where you tapped (toasts can hide behind sheets).
enum SaveState { case idle, saving, saved }

struct InlineSave: View {
    let state: SaveState
    let dirty: Bool
    let action: () -> Void

    var body: some View {
        switch state {
        case .saving:
            ProgressView().controlSize(.small)
        case .saved:
            Label("Saved", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.green)
                .transition(.opacity.combined(with: .scale))
        case .idle:
            if dirty { Button("Save", action: action).bold() }
        }
    }
}

/// The brand on a product card: small and plain, above the photo. Live drops get a solid hot badge instead.
struct BrandTag: View {
    let text: String
    var live = false
    var onWhite = false

    var body: some View {
        let t = Text(text)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        if live {
            t.foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(Theme.hot))
        } else {
            t.foregroundStyle(onWhite ? Theme.bg.opacity(0.75) : Theme.ink.opacity(0.85))
        }
    }
}
