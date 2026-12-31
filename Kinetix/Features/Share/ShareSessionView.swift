import SwiftUI
import SwiftData
import PhotosUI
import CoreLocation
import TrainingEngine

/// Pick a card style, preview it, then share (any app), save to Photos, or send the sticker
/// straight to Instagram Stories.
struct ShareSessionView: View {
    enum Source {
        case run(RunLogModel)
        case strength(StrengthLogModel, records: Int)
    }

    let source: Source
    let units: UnitSystem

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<UserProfileModel> { $0.deletedAt == nil }) private var profiles: [UserProfileModel]
    @State private var style: ShareCardStyle = .map
    /// Runs: a whole-run card, a see-through sticker, or one of the run screen's stat cards.
    enum Tab { case card, sticker, runDetails }
    @State private var tab: Tab = .card
    /// One of the extra designs (nil: one of the classic styles above).
    @State private var design: ShareDesign?
    @State private var story: RunStory?
    @State private var diaryNote = ""
    @State private var raceName = ""
    @State private var raceBib = ""
    @AppStorage("share.sticker.darkText") private var darkText = false
    @AppStorage("share.card.background") private var cardBackground: ShareBackground = .original
    @AppStorage("share.details.splits") private var showSplits = true
    @AppStorage("share.details.pace") private var showPace = true
    @AppStorage("share.details.heartRate") private var showHeartRate = true
    @AppStorage("share.details.efforts") private var showEfforts = true
    @State private var zones: HeartRateZones?
    @State private var previousBests: [BestEffortDistance: Double] = [:]
    @AppStorage("share.hideRouteEnds") private var hideEnds = true
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var mapImage: UIImage?
    @State private var rendered: UIImage?
    @State private var savedMessage: String?

    private var isRun: Bool { if case .run = source { return true } else { return false } }

    private var options: ShareDetailOptions {
        ShareDetailOptions(splits: showSplits, pace: showPace, heartRate: showHeartRate, effortsAndElevation: showEfforts)
    }

    private var styles: [ShareCardStyle] { isRun ? ShareCardStyle.allCases : [.map, .photo, .sticker] }

    private var data: ShareCardData {
        switch source {
        case .run(let log): return .run(log, units: units, hideEnds: hideEnds, zones: zones, previousBests: previousBests)
        case .strength(let log, let records): return .strength(log, units: units, records: records)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: KXSpacing.lg) {
                    if isRun {
                        Picker("Share", selection: $tab) {
                            Text("Card").tag(Tab.card)
                            Text("Sticker").tag(Tab.sticker)
                            Text("Run details").tag(Tab.runDetails)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("share.tab")
                    }
                    if tab == .runDetails, case .run(let log) = source {
                        RunDetailsShareView(log: log, units: units)
                    } else {
                    if isRun {
                        styleChips
                    } else {
                        Picker("Style", selection: $style) {
                            ForEach(styles) { Text($0 == .map && !isRun ? "Card" : $0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("share.style")
                    }

                    preview

                    if (design == nil && style == .photo) || design?.needsPhoto == true {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label(photo == nil ? "Choose a photo" : "Change photo", systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(.kx(.secondary, fullWidth: true))
                    }
                    designInputs
                    if design == nil && style == .details { detailToggles }
                    if isRun && (design != nil || style != .details) {
                        Toggle(isOn: $hideEnds) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hide start and finish").font(KXFont.bodyEmphasis)
                                Text("Leaves the first and last 200 m off the map so it doesn't show where you live.")
                                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                            }
                        }
                        .kxCard()
                    }
                    if (design == nil && (style == .sticker || style == .details)) || design?.isSticker == true {
                        Text("A transparent sticker: share it to Instagram Stories and lay it over your own photo.")
                            .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    }
                    if let savedMessage {
                        Label(savedMessage, systemImage: "checkmark.circle.fill").font(KXFont.callout).symbolRenderingMode(.multicolor)
                    }
                    }
                }
                .padding(KXSpacing.screenMargin)
            }
            .background(KXColor.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { if tab != .runDetails { actions } }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(KXColor.accent)
        .task(id: hideEnds) {
            if case .run(let log) = source {
                if zones == nil { loadRunContext(for: log) }
                let place = story?.place
                story = RunStory(log, data: data, zones: zones)
                story?.place = place
                mapImage = await ShareService.mapImage(for: hideEnds ? RunAnalysis.privacyTrimmed(log.route) : log.route)
                if place == nil, let start = log.route.first {
                    story?.place = await Self.placeName(latitude: start.latitude, longitude: start.longitude)
                }
            }
            renderCard()
        }
        .onChange(of: style) { renderCard() }
        .onChange(of: design) { renderCard() }
        .onChange(of: darkText) { renderCard() }
        .onChange(of: cardBackground) { renderCard() }
        .onChange(of: diaryNote) { renderCard() }
        .onChange(of: raceName) { renderCard() }
        .onChange(of: raceBib) { renderCard() }
        .onChange(of: tab) { _, new in
            // Each tab starts on its classic style.
            if new == .sticker, design?.isSticker != true, style != .sticker { design = nil; style = .sticker }
            if new == .card, design?.isSticker == true || (design == nil && style == .sticker) { design = nil; style = .map }
        }
        .onChange(of: options) { renderCard() }
        .onChange(of: photoItem) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    photo = image
                    renderCard()
                }
            }
        }
    }

    private var preview: some View {
        ZStack {
            if (design == nil && (style == .sticker || style == .details)) || design?.isSticker == true
                || (design != nil && cardBackground == .clear) {
                // A dark backdrop so the sticker is visible.
                RoundedRectangle(cornerRadius: KXRadius.md).fill(CardColor.surfaceTint)
            }
            if let rendered {
                Image(uiImage: rendered).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: KXRadius.md))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: 300)
        .frame(minHeight: 300)
        .accessibilityLabel("Preview of the \(style.rawValue.lowercased()) card")
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: KXSpacing.sm) {
            if let rendered {
                ShareLink(item: ShareImage(image: rendered),
                          preview: SharePreview(data.title, image: Image(uiImage: rendered))) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.kx(.primary, fullWidth: true))
                .accessibilityIdentifier("share.share")
                HStack(spacing: KXSpacing.sm) {
                    Button {
                        UIImageWriteToSavedPhotosAlbum(rendered, nil, nil, nil)
                        savedMessage = "Saved to Photos"
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.kx(.outlined, fullWidth: true))
                    if ShareService.canShareToInstagramStories {
                        Button {
                            if design != nil {
                                ShareService.shareToInstagramStories(sticker: rendered, background: nil)
                            } else if let sticker = ShareService.render(data, style: style == .details ? .details : .sticker, mapImage: nil,
                                                                        photo: nil, options: options) {
                                ShareService.shareToInstagramStories(sticker: sticker, background: style == .photo ? photo : nil)
                            }
                        } label: {
                            Label("Stories", systemImage: "camera.circle")
                        }
                        .buttonStyle(.kx(.outlined, fullWidth: true))
                    }
                }
            }
        }
        .padding(KXSpacing.screenMargin)
        .background(KXColor.background)
    }

    private func renderCard() {
        if let design, let story {
            let renderer = ImageRenderer(content: ShareDesignView(design: design, story: story, photo: photo, note: diaryNote,
                                                                  raceName: raceName, bib: raceBib, darkText: darkText,
                                                                  background: cardBackground))
            renderer.scale = 3
            renderer.isOpaque = !design.isSticker && cardBackground != .clear
            rendered = renderer.uiImage
            return
        }
        rendered = ShareService.render(data, style: style, mapImage: mapImage, photo: photo, options: options)
    }

    // MARK: Choosing a style

    /// A classic style or one of the extra designs.
    enum Choice: Hashable {
        case classic(ShareCardStyle)
        case design(ShareDesign)
    }

    private var current: Choice { design.map(Choice.design) ?? .classic(style) }

    /// The styles for this tab in a few small groups, so it's a quick scroll rather than a long list.
    private var groups: [(title: String, items: [Choice])] {
        guard let story else { return [] }
        let designs = { (group: ShareDesign.Group) in ShareDesign.available(group, for: story).map(Choice.design) }
        if tab == .sticker {
            return [("Classic", [.classic(.sticker)]),
                    ("On a photo", designs(.onPhoto)),
                    ("Side of a landscape photo", designs(.sideOfPhoto))].filter { !$0.items.isEmpty }
        }
        return [("Classic", [.classic(.map), .classic(.photo), .classic(.details)]),
                ("Run data", designs(.runData)),
                ("Stories", designs(.stories))].filter { !$0.items.isEmpty }
    }

    private var styleChips: some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                KXOverline(group.title)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: KXSpacing.xs) {
                        ForEach(group.items, id: \.self) { item in chip(item) }
                    }
                }
            }
        }
        .accessibilityIdentifier("share.style")
    }

    private func chip(_ item: Choice) -> some View {
        let selected = item == current
        let (title, symbol): (String, String) = {
            switch item {
            case .classic(let style):
                switch style {
                case .map: return ("Map", "map")
                case .photo: return ("Photo", "photo")
                case .details: return ("Details", "chart.bar.doc.horizontal")
                case .sticker: return ("Route", "point.topleft.down.to.point.bottomright.curvepath")
                }
            case .design(let design): return (design.title, design.symbol)
            }
        }()
        return Button {
            switch item {
            case .classic(let style):
                design = nil
                self.style = style
            case .design(let chosen):
                design = chosen
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                Text(title).font(KXFont.caption).lineLimit(1)
            }
            .frame(width: 78, height: 58)
            .foregroundStyle(selected ? KXColor.onInverted : KXColor.ink)
            .background(selected ? KXColor.inverted : KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// What a few designs ask for: notes for the diary, the race's name and number.
    @ViewBuilder private var designInputs: some View {
        if let design, !design.isSticker {
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                KXOverline("Background")
                Picker("Background", selection: $cardBackground) {
                    ForEach(ShareBackground.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("share.background")
            }
        }
        if design?.needsNote == true {
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                KXOverline("Diary notes")
                TextField("A line or two about the run (optional)", text: $diaryNote, axis: .vertical)
                    .lineLimit(3...6)
                    .font(KXFont.body)
            }
            .kxCard()
        }
        if design?.needsRace == true {
            VStack(alignment: .leading, spacing: KXSpacing.sm) {
                KXOverline("Race")
                TextField("Race name, e.g. Richmond Half", text: $raceName).font(KXFont.body)
                TextField("Bib number (optional)", text: $raceBib).font(KXFont.body).keyboardType(.numberPad)
            }
            .kxCard()
        }
        if design?.isSticker == true {
            Toggle(isOn: $darkText) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dark text").font(KXFont.bodyEmphasis)
                    Text("For light photos: snow, sand, a bright sky.").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                }
            }
            .kxCard()
        }
    }

    /// "Richmond Park": the area at the start of the run, for the stamp and headline.
    private static func placeName(latitude: Double, longitude: Double) async -> String? {
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude)).first
        return placemark?.areasOfInterest?.first ?? placemark?.subLocality ?? placemark?.locality
    }

    /// Ticks for what the Details card shows.
    private var detailToggles: some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            KXOverline("Share run details")
            VStack(spacing: 0) {
                detailToggle("Splits", detail: "Pace for each \(units == .metric ? "km" : "mile"), as bars", isOn: $showSplits)
                Divider().overlay(KXColor.border)
                detailToggle("Time on pace", detail: "Each rep against its target", isOn: $showPace)
                Divider().overlay(KXColor.border)
                detailToggle("Heart rate", detail: "Average, max and time in zones", isOn: $showHeartRate)
                Divider().overlay(KXColor.border)
                detailToggle("Best efforts & elevation", detail: "Your fastest efforts and the climb", isOn: $showEfforts)
            }
            .kxCard(padding: 0)
        }
    }

    private func detailToggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                Text(detail).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
        }
        .padding(.horizontal, KXSpacing.md)
        .padding(.vertical, KXSpacing.sm)
    }

    /// Heart-rate zones and the best times from earlier runs (for "new best").
    private func loadRunContext(for log: RunLogModel) {
        let runs = ((try? context.fetch(FetchDescriptor<RunLogModel>())) ?? [])
            .filter { $0.isFinished && !$0.isSoftDeleted }
        zones = StrainService.zones(profile: profiles.first?.profile, runs: runs)
        var bests: [BestEffortDistance: Double] = [:]
        for run in runs where run.id != log.id && run.startedAt < log.startedAt && run.countsTowardsHistory
            && !run.isImportedFromStrava && run.distanceMeters >= 1000 {
            for (distance, seconds) in RunAnalysis.bestEfforts(route: run.route) where bests[distance].map({ seconds < $0 }) ?? true {
                bests[distance] = seconds
            }
        }
        previousBests = bests
    }
}
