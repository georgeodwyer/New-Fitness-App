import SwiftUI
import PhotosUI
import TrainingEngine

/// The three ways to share a milestone or best.
enum TrophyCardStyle: String, CaseIterable, Identifiable {
    case medal = "Medal"
    case poster = "Poster"
    case sticker = "Sticker"
    var id: String { rawValue }
}

/// A 9:16 card (1080 × 1920 rendered at 3×), or a see-through sticker.
struct TrophyCardView: View {
    let content: TrophyContent
    let style: TrophyCardStyle
    var route: [RoutePoint] = []

    var body: some View {
        switch style {
        case .medal: medalCard
        case .poster: posterCard
        case .sticker: sticker
        }
    }

    private var dateText: String { content.date.formatted(.dateTime.day().month(.abbreviated).year()) }

    // MARK: Medal: dark, the medal glowing, the number and the route.

    private var medalCard: some View {
        ZStack {
            RadialGradient(colors: [content.accent.opacity(0.28), CardColor.ground], center: UnitPoint(x: 0.5, y: 0.3),
                           startRadius: 10, endRadius: 360)
            VStack(spacing: 0) {
                HStack {
                    CardWordmark(height: 18, colour: CardColor.volt)
                    Spacer()
                }
                Spacer(minLength: 24)
                if let milestone = content.milestone {
                    MedalView(milestone: milestone, size: 210)
                } else {
                    bestBadge(size: 210)
                }
                Spacer(minLength: 24)
                Text(content.headline.joined(separator: " "))
                    .font(CardFont.condensed(48))
                    .foregroundStyle(CardColor.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                Text(content.value)
                    .font(CardFont.condensed(38))
                    .foregroundStyle(content.accent)
                    .padding(.top, 4)
                if let improvement = content.improvement {
                    Text(improvement.uppercased())
                        .font(CardFont.condensed(16, .condensedSemiBold)).tracking(1)
                        .foregroundStyle(CardColor.good)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(CardColor.good.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.top, 8)
                }
                Text("\(content.detail) · \(dateText)")
                    .font(CardFont.text(13))
                    .foregroundStyle(CardColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                Spacer(minLength: 16)
                if route.count > 1 {
                    RouteShape(route: route)
                        .stroke(CardColor.run, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .frame(width: 130, height: 90)
                } else {
                    Color.clear.frame(height: 30)
                }
            }
            .padding(26)
        }
        .frame(width: 360, height: 640)
    }

    /// A best's round badge: a stopwatch, road or barbell in the best's colour.
    private func bestBadge(size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(content.accent.opacity(0.35), lineWidth: 3)
            Circle().fill(content.accent.opacity(0.14)).padding(size * 0.07)
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: size * 0.2, weight: .bold))
                Text("PERSONAL BEST").font(CardFont.label(size * 0.07)).tracking(2)
            }
            .foregroundStyle(content.accent)
        }
        .frame(width: size, height: size)
    }

    private var symbol: String {
        guard case .best(let best) = content.trophy else { return "medal.fill" }
        switch best.kind {
        case .distance: return "stopwatch.fill"
        case .longestRun: return "road.lanes"
        case .lift: return "dumbbell.fill"
        }
    }

    // MARK: Poster: huge type on a bold colour, like a race poster.

    private var posterCard: some View {
        ZStack(alignment: .topLeading) {
            content.accent
            VStack(alignment: .leading, spacing: 0) {
                CardWordmark(height: 18, colour: CardColor.onVolt)
                Spacer(minLength: 20)
                ForEach(content.headline, id: \.self) { word in
                    Text(word)
                        .font(CardFont.condensed(132))
                        .lineLimit(1)
                        .minimumScaleFactor(0.35)
                        .frame(height: 118, alignment: .leading)
                }
                Spacer(minLength: 20)
                Rectangle().frame(height: 2.5)
                HStack(alignment: .top) {
                    ForEach(Array(content.stats.prefix(3).enumerated()), id: \.offset) { _, stat in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stat.label.uppercased()).font(CardFont.label(12)).tracking(1.5)
                            Text(stat.value).font(CardFont.condensed(30)).lineLimit(1).minimumScaleFactor(0.5)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 10)
                Text(dateText).font(CardFont.text(12, .semiBold)).padding(.top, 18)
            }
            .foregroundStyle(CardColor.onVolt)
            .padding(26)
        }
        .frame(width: 360, height: 640)
    }

    // MARK: Sticker: a tilted badge with a see-through background, for your own photo.

    private var sticker: some View {
        VStack(spacing: 2) {
            Text(content.headline.joined(separator: " · ")).font(CardFont.label(15)).tracking(2)
                .foregroundStyle(content.accent)
            Text(content.value).font(CardFont.condensed(76)).foregroundStyle(content.accent)
                .lineLimit(1).minimumScaleFactor(0.5)
            if let improvement = content.improvement {
                Text(improvement.uppercased()).font(CardFont.condensed(17, .condensedSemiBold)).tracking(1).foregroundStyle(CardColor.good)
            }
            CardWordmark(height: 14, colour: CardColor.volt).padding(.top, 6)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .background(CardColor.ground, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(content.accent, lineWidth: 4))
        .rotationEffect(.degrees(-6))
        .padding(30)
    }
}

/// Pick a style, preview it and share it (or save it, or open it in Instagram Stories).
struct TrophyShareView: View {
    let trophy: Trophy
    let units: UnitSystem
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var style: TrophyCardStyle = .medal
    @State private var rendered: UIImage?
    @State private var route: [RoutePoint] = []
    @State private var saved = false

    private var content: TrophyContent { TrophyContent(trophy, units: units) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: KXSpacing.lg) {
                    Picker("Style", selection: $style) {
                        ForEach(TrophyCardStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("trophy.style")
                    preview
                    Text(caption).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary).multilineTextAlignment(.center)
                    actions
                }
                .padding(KXSpacing.screenMargin)
            }
            .background(KXColor.background.ignoresSafeArea())
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                route = MilestoneService.route(runId: trophy.runId, in: context)
                render()
            }
            .onChange(of: style) { _, _ in render() }
        }
        .tint(KXColor.accent)
    }

    private var caption: String {
        switch style {
        case .medal: return "Your medal, the result and your route."
        case .poster: return "Big and bold, like a race poster."
        case .sticker: return "See-through: put it on your own photo in Stories."
        }
    }

    private var preview: some View {
        Group {
            if let rendered {
                Image(uiImage: rendered).resizable().scaledToFit()
                    .background(style == .sticker ? AnyShapeStyle(KXColor.surfaceTint) : AnyShapeStyle(Color.clear))
                    .clipShape(RoundedRectangle(cornerRadius: KXRadius.md))
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: 280)
        .frame(minHeight: 300)
        .accessibilityLabel("Preview of the \(style.rawValue.lowercased()) card")
    }

    @ViewBuilder private var actions: some View {
        if let rendered {
            ShareLink(item: ShareImage(image: rendered), preview: SharePreview(trophy.title, image: Image(uiImage: rendered))) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.kx(.primary, fullWidth: true))
            .accessibilityIdentifier("trophy.share")
            HStack(spacing: KXSpacing.sm) {
                Button {
                    UIImageWriteToSavedPhotosAlbum(rendered, nil, nil, nil)
                    saved = true
                } label: {
                    Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                }
                .buttonStyle(.kx(.outlined, fullWidth: true))
                if ShareService.canShareToInstagramStories {
                    Button {
                        if let sticker = Self.render(content, style: .sticker, route: []) {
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

    private func render() {
        saved = false
        rendered = Self.render(content, style: style, route: route)
    }

    static func render(_ content: TrophyContent, style: TrophyCardStyle, route: [RoutePoint]) -> UIImage? {
        let renderer = ImageRenderer(content: TrophyCardView(content: content, style: style, route: route))
        renderer.scale = 3
        renderer.isOpaque = style != .sticker
        return renderer.uiImage
    }
}

/// The Kinetix logo (chevrons and wordmark) in one colour, for award cards.
struct CardWordmark: View {
    let height: CGFloat
    let colour: Color

    var body: some View {
        Image("WordmarkWhite")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .foregroundStyle(colour)
            .accessibilityLabel("Kinetix")
    }
}
