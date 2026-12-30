import SwiftUI
import SwiftData
import TrainingEngine

/// The background a run stat card is shared on.
enum StatCardBackground: String, CaseIterable, Identifiable {
    case light = "Light"
    case dark = "Dark"
    case seeThrough = "See-through"
    var id: String { rawValue }
}

/// A run screen card ready to share: the card as it looks in the app, then the date, distance
/// and the Kinetix logo, on the chosen background.
struct RunStatShareCard: View {
    let card: RunStatCard
    let log: RunLogModel
    let units: UnitSystem
    let background: StatCardBackground

    private var scheme: ColorScheme { background == .light ? .light : .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            card.view(log: log, units: units)
            HStack {
                Text("\(log.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(DisplayFormat(units: units).distance(log.distanceMeters, decimals: 2))")
                    .font(KXFont.caption)
                    .foregroundStyle(background == .seeThrough ? Color.white : KXColor.inkSecondary)
                Spacer()
                Image("WordmarkWhite")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 12)
                    .foregroundStyle(background == .light ? KXColor.inkSecondary : CardColor.volt)
                    .accessibilityLabel("Kinetix")
            }
            .padding(.horizontal, KXSpacing.xs)
        }
        .padding(KXSpacing.md)
        .background(background == .seeThrough ? Color.clear : KXColor.background,
                    in: RoundedRectangle(cornerRadius: KXRadius.lg, style: .continuous))
        .frame(width: 380)
        .environment(\.colorScheme, scheme)
        .environment(\.kxCardSeeThrough, background == .seeThrough)
        .dynamicTypeSize(.large)
    }
}

/// Share → Run details: every card from the run screen, one at a time, as an image to share,
/// copy (to paste into Messages, WhatsApp or a story), save or send to Instagram Stories.
struct RunDetailsShareView: View {
    let log: RunLogModel
    let units: UnitSystem
    @Environment(\.modelContext) private var context
    @AppStorage("share.statCard.background") private var backgroundRaw = StatCardBackground.light.rawValue
    @State private var selected: RunStatCard?
    @State private var image: UIImage?
    @State private var message: String?

    private var cards: [RunStatCard] { RunStatCard.available(for: log) }
    private var background: StatCardBackground { StatCardBackground(rawValue: backgroundRaw) ?? .light }
    private var current: RunStatCard? { selected ?? cards.first }

    var body: some View {
        VStack(spacing: KXSpacing.md) {
            chips
            pages
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                KXOverline("Background")
                Picker("Background", selection: $backgroundRaw) {
                    ForEach(StatCardBackground.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("share.statBackground")
            }
            actions
            if let message {
                Text(message).font(KXFont.caption).foregroundStyle(KXColor.success)
            }
        }
        .onAppear { if selected == nil { selected = cards.first } }
        .task(id: "\(current?.rawValue ?? "")-\(backgroundRaw)") {
            message = nil
            image = render()
        }
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: KXSpacing.xs) {
                    ForEach(cards) { card in
                        Button { withAnimation { selected = card } } label: {
                            Text(card.title)
                                .font(KXFont.captionEmphasis)
                                .padding(.horizontal, KXSpacing.md)
                                .padding(.vertical, KXSpacing.xs)
                                .foregroundStyle(card == current ? KXColor.onInverted : KXColor.ink)
                                .background(card == current ? KXColor.inverted : KXColor.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(card)
                    }
                }
            }
            .onChange(of: selected) { _, card in
                if let card { withAnimation { proxy.scrollTo(card, anchor: .center) } }
            }
        }
        .accessibilityIdentifier("share.statChips")
    }

    /// Swipe between cards; each is shown as the image that will be shared.
    private var pages: some View {
        TabView(selection: Binding(get: { current ?? .summary }, set: { selected = $0 })) {
            ForEach(cards) { card in
                ScrollView {
                    Group {
                        if card == current, let image {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else {
                            ProgressView().frame(height: 200)
                        }
                    }
                    .frame(maxWidth: 320)
                    .background(background == .seeThrough ? AnyShapeStyle(Color.gray.opacity(0.5)) : AnyShapeStyle(Color.clear),
                                in: RoundedRectangle(cornerRadius: KXRadius.lg))
                    .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
                    .padding(.vertical, KXSpacing.sm)
                }
                .tag(card)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .frame(height: 440)
        .accessibilityLabel("Preview of the \(current?.title.lowercased() ?? "") card")
    }

    @ViewBuilder private var actions: some View {
        if let image, let current {
            VStack(spacing: KXSpacing.sm) {
                ShareLink(item: ShareImage(image: image), preview: SharePreview(current.title, image: Image(uiImage: image))) {
                    Label("Share card", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.kx(.primary, fullWidth: true))
                .accessibilityIdentifier("share.statShare")
                HStack(spacing: KXSpacing.sm) {
                    Button {
                        UIPasteboard.general.image = image
                        message = "Copied. Paste it into a message or story."
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.kx(.outlined, fullWidth: true))
                    .accessibilityIdentifier("share.statCopy")
                    Button {
                        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                        message = "Saved to Photos"
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.kx(.outlined, fullWidth: true))
                    if ShareService.canShareToInstagramStories {
                        Button {
                            // Stories get the see-through version, to sit over a photo or video.
                            if let sticker = render(background: .seeThrough) {
                                ShareService.shareToInstagramStories(sticker: sticker, background: nil)
                            }
                        } label: {
                            Label("Stories", systemImage: "camera.circle")
                        }
                        .buttonStyle(.kx(.outlined, fullWidth: true))
                    }
                }
            }
        }
    }

    private func render(background override: StatCardBackground? = nil) -> UIImage? {
        guard let current else { return nil }
        let style = override ?? background
        let renderer = ImageRenderer(content: RunStatShareCard(card: current, log: log, units: units, background: style)
            .modelContext(context))
        renderer.scale = 3
        renderer.isOpaque = false
        return renderer.uiImage
    }
}
