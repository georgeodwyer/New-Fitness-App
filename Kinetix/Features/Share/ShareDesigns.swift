import SwiftUI
import TrainingEngine

// The extra share designs for runs: cards (run data and stories) and stickers. Each is drawn
// from `RunStory`, worked out once from the run. Cards are 9:16 (1080 × 1920 at 3×); stickers
// are see-through to lay over a photo.

/// One extra design.
enum ShareDesign: String, CaseIterable, Identifiable {
    // Cards: run data
    case minimalRoute, neonRoute, paceHeat, splitsSkyline, bigType, kmMarkers, heartRoute
    case departureBoard, intervalBlocks, heartbeat, beatPerKm, contourMap, speedo
    // Cards: stories
    case raceBib, passportStamp, receipt, boardingPass, diary, polaroids, raceDay
    // Stickers on a photo
    case statsStack, routeStatsRow, bigCorner, roundBadge, paceRoute, splitsBars, hillProfile
    // Stickers down the side of a landscape photo
    case sideColumn, shadedStrip, verticalLine, baselineRow, headlineCorner, ruledColumn

    var id: String { rawValue }

    enum Group: String {
        case runData = "Run data", stories = "Stories", onPhoto = "On a photo", sideOfPhoto = "Side of photo"
    }

    var group: Group {
        switch self {
        case .minimalRoute, .neonRoute, .paceHeat, .splitsSkyline, .bigType, .kmMarkers, .heartRoute,
             .departureBoard, .intervalBlocks, .heartbeat, .beatPerKm, .contourMap, .speedo: return .runData
        case .raceBib, .passportStamp, .receipt, .boardingPass, .diary, .polaroids, .raceDay: return .stories
        case .statsStack, .routeStatsRow, .bigCorner, .roundBadge, .paceRoute, .splitsBars, .hillProfile: return .onPhoto
        case .sideColumn, .shadedStrip, .verticalLine, .baselineRow, .headlineCorner, .ruledColumn: return .sideOfPhoto
        }
    }

    var isSticker: Bool { group == .onPhoto || group == .sideOfPhoto }

    var title: String {
        switch self {
        case .minimalRoute: return "Minimal"
        case .neonRoute: return "Neon"
        case .paceHeat: return "Pace map"
        case .splitsSkyline: return "Splits"
        case .bigType: return "Big type"
        case .kmMarkers: return "Km markers"
        case .heartRoute: return "Heart map"
        case .departureBoard: return "Departures"
        case .intervalBlocks: return "Intervals"
        case .heartbeat: return "Heartbeat"
        case .beatPerKm: return "Beat per km"
        case .contourMap: return "Contours"
        case .speedo: return "Speedo"
        case .raceBib: return "Race bib"
        case .passportStamp: return "Stamp"
        case .receipt: return "Receipt"
        case .boardingPass: return "Boarding pass"
        case .diary: return "Diary"
        case .polaroids: return "Polaroids"
        case .raceDay: return "Race day"
        case .statsStack: return "Stats stack"
        case .routeStatsRow: return "Route + stats"
        case .bigCorner: return "Big corner"
        case .roundBadge: return "Badge"
        case .paceRoute: return "Pace route"
        case .splitsBars: return "Splits bars"
        case .hillProfile: return "Hills"
        case .sideColumn: return "Column"
        case .shadedStrip: return "Shaded strip"
        case .verticalLine: return "Vertical"
        case .baselineRow: return "Baseline"
        case .headlineCorner: return "Headline"
        case .ruledColumn: return "Ruled"
        }
    }

    var symbol: String {
        switch self {
        case .minimalRoute, .neonRoute, .routeStatsRow: return "point.topleft.down.to.point.bottomright.curvepath"
        case .paceHeat, .paceRoute: return "flame"
        case .splitsSkyline, .splitsBars: return "chart.bar.fill"
        case .bigType, .bigCorner: return "textformat.size"
        case .kmMarkers: return "mappin.and.ellipse"
        case .heartRoute: return "heart.fill"
        case .heartbeat, .beatPerKm: return "waveform.path.ecg"
        case .departureBoard: return "tram.fill"
        case .intervalBlocks: return "square.stack.3d.up.fill"
        case .contourMap, .hillProfile: return "mountain.2.fill"
        case .speedo: return "speedometer"
        case .raceBib, .raceDay: return "flag.checkered"
        case .passportStamp: return "seal"
        case .receipt: return "receipt"
        case .boardingPass: return "airplane"
        case .diary: return "book.closed"
        case .polaroids: return "photo.on.rectangle"
        case .statsStack, .sideColumn, .ruledColumn: return "list.bullet"
        case .roundBadge: return "circle.circle"
        case .shadedStrip: return "rectangle.righthalf.filled"
        case .verticalLine: return "text.alignleft"
        case .baselineRow: return "underline"
        case .headlineCorner: return "textformat"
        }
    }

    /// Asks for something when chosen: a photo, a note, or race details.
    var needsPhoto: Bool { self == .polaroids }
    var needsNote: Bool { self == .diary }
    var needsRace: Bool { self == .raceDay }

    /// The run has what this design shows.
    func isAvailable(for story: RunStory) -> Bool {
        switch self {
        case .minimalRoute, .neonRoute, .routeStatsRow, .passportStamp: return story.route.count > 1
        case .paceHeat, .paceRoute: return story.route.count > 1 && story.routePaceShares.count == story.route.count
        case .kmMarkers: return story.route.count > 1 && story.splits.count >= 2
        case .heartRoute: return story.route.count > 1 && story.routeZones.contains { $0 > 0 }
        case .splitsSkyline, .splitsBars, .departureBoard, .receipt: return story.splits.count >= 2
        case .intervalBlocks: return story.reps.count >= 2
        case .heartbeat: return story.heartSamples.count >= 10
        case .beatPerKm: return story.splits.count >= 2 && story.splits.filter { $0.averageHeartRate != nil }.count >= 2
        case .contourMap: return story.route.count > 1 && (story.elevationGain ?? 0) >= 20
        case .hillProfile: return story.elevationProfile.count >= 3
        default: return true
        }
    }

    static func available(_ group: Group, for story: RunStory) -> [ShareDesign] {
        allCases.filter { $0.group == group && $0.isAvailable(for: story) }
    }
}

/// What the run designs draw from, worked out once from the run.
struct RunStory {
    var title: String
    var start: Date
    var end: Date
    var units: UnitSystem
    var distanceMeters: Double
    var durationSeconds: Double
    var averagePace: Pace?
    var averageHeartRate: Double?
    var maxHeartRate: Double?
    var effort: Double
    var runType: String
    /// Privacy-trimmed when asked.
    var route: [RoutePoint]
    /// Each route point's pace, 0 (slowest) to 1 (fastest) across the run.
    var routePaceShares: [Double]
    /// Each route point's heart-rate zone (0 when not known).
    var routeZones: [Int]
    var splits: [Split]
    var reps: [RunShareDetails.Rep]
    var repTarget: String?
    var zoneSeconds: [Double]
    var elevationProfile: [Double]
    var elevationGain: Double?
    /// "Richmond Park", from the start of the route (looked up when sharing).
    var place: String?
    /// Fastest and slowest pace seen (seconds per km), for the heat map's key.
    var fastestPace: Double?
    var slowestPace: Double?
    var newBest: String?
    /// The run's heart rate over time, and the runner's zones (for colouring).
    var heartSamples: [HeartRateSample]
    var zones: HeartRateZones?

    func zone(for bpm: Double) -> Int { zones?.zone(for: bpm) ?? 0 }

    private var format: DisplayFormat { DisplayFormat(units: units) }
    var distanceText: String { String(format: "%.2f", Units.distance(meters: distanceMeters, in: units)) }
    var distanceShort: String { String(format: "%.1f", Units.distance(meters: distanceMeters, in: units)) }
    var unitLabel: String { Units.distanceUnitLabel(units) }
    var timeText: String { Units.formatMinutesSeconds(durationSeconds) }
    var paceText: String { averagePace.map { Units.formatPace($0, units: units) } ?? "–:––" }
    var paceUnit: String { Units.paceUnitLabel(units) }
    var splitUnit: String { units == .metric ? "KM" : "MI" }
    var dateText: String { start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }

    @MainActor
    init(_ log: RunLogModel, data: ShareCardData, zones: HeartRateZones?) {
        title = data.title
        start = log.startedAt
        end = log.finishedAt ?? log.startedAt.addingTimeInterval(log.durationSeconds)
        units = data.units
        distanceMeters = log.distanceMeters
        durationSeconds = log.durationSeconds
        averagePace = log.averagePace
        averageHeartRate = log.averageHeartRate
        maxHeartRate = log.maxHeartRate
        effort = log.effort
        switch log.runType {
        case .easy?: runType = "Easy run"
        case .recovery?: runType = "Recovery run"
        case .long?: runType = "Long run"
        case .tempo?: runType = "Tempo"
        case .intervals?: runType = "Intervals"
        case nil: runType = "Run"
        }
        route = data.route
        splits = Split.fillingHeartRates(log.splits, samples: log.heartRateSamples)
        reps = data.details?.reps ?? []
        repTarget = data.details?.repTarget
        zoneSeconds = data.details?.zoneSeconds ?? []
        elevationProfile = data.details?.elevationProfile ?? []
        elevationGain = data.details?.elevationGain
        newBest = data.details?.efforts.first(where: \.isNewBest).map { "New \($0.name) best" }

        // Pace along the route: over the last ~20 s at each point, as a share of the run's range.
        var paces: [Double?] = []
        for (index, point) in route.enumerated() {
            var back = index
            while back > 0 && point.elapsed - route[back].elapsed < 20 { back -= 1 }
            guard back < index else { paces.append(nil); continue }
            var meters = 0.0
            for i in back..<index {
                meters += Geo.distance(route[i].latitude, route[i].longitude, route[i + 1].latitude, route[i + 1].longitude)
            }
            let seconds = point.elapsed - route[back].elapsed
            paces.append(meters > 5 && seconds > 0 ? seconds / meters * 1000 : nil)
        }
        let known = paces.compactMap { $0 }.filter { $0 > 120 && $0 < 900 }.sorted()
        if known.count >= 5 {
            // Ignore the very ends (GPS wobble, stopping at the end).
            let fast = known[known.count / 20], slow = known[known.count - 1 - known.count / 20]
            fastestPace = fast
            slowestPace = slow
            let span = max(slow - fast, 1)
            var last = 0.5
            routePaceShares = paces.map { pace in
                guard let pace else { return last }
                last = min(max((slow - pace) / span, 0), 1)
                return last
            }
        } else {
            routePaceShares = []
        }

        // Heart-rate zone along the route.
        let samples = log.heartRateSamples
        heartSamples = samples
        self.zones = zones
        if let zones, !samples.isEmpty {
            var j = 0
            routeZones = route.map { point in
                while j + 1 < samples.count && samples[j + 1].elapsed <= point.elapsed { j += 1 }
                return zones.zone(for: samples[j].bpm)
            }
        } else {
            routeZones = []
        }
    }
}

// MARK: - Drawing helpers

/// Route points placed in a rectangle, keeping its shape (as `RouteShape` draws it).
private func project(_ route: [RoutePoint], in rect: CGRect) -> [CGPoint] {
    guard route.count > 1 else { return [] }
    let midLat = route.map(\.latitude).reduce(0, +) / Double(route.count) * .pi / 180
    let xs = route.map { $0.longitude * cos(midLat) }
    let ys = route.map(\.latitude)
    guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
    let width = max(maxX - minX, 1e-9), height = max(maxY - minY, 1e-9)
    let scale = min(rect.width / width, rect.height / height)
    let offsetX = rect.minX + (rect.width - width * scale) / 2
    let offsetY = rect.minY + (rect.height - height * scale) / 2
    return zip(xs, ys).map { CGPoint(x: offsetX + ($0 - minX) * scale, y: offsetY + (maxY - $1) * scale) }
}

/// A route drawn in many colours, one per stretch (pace or heart-rate zone).
private struct ColouredRoute: View {
    let route: [RoutePoint]
    let colour: (Int) -> Color
    var lineWidth: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            let points = project(route, in: CGRect(origin: .zero, size: size).insetBy(dx: lineWidth, dy: lineWidth))
            guard points.count > 1 else { return }
            for index in 1..<points.count {
                var path = Path()
                path.move(to: points[index - 1])
                path.addLine(to: points[index])
                context.stroke(path, with: .color(colour(index)), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// The item at an index, or nil past the end.
private func pick<T>(_ array: [T], _ index: Int) -> T? { array.indices.contains(index) ? array[index] : nil }

/// Slow (blue) to fast (red).
private func paceColour(_ share: Double) -> Color {
    let stops: [(Double, Color)] = [(0, CardColor.run), (0.4, CardColor.good), (0.7, CardColor.warn), (1, CardColor.hot)]
    for index in 1..<stops.count where share <= stops[index].0 {
        let (a, ca) = stops[index - 1], (b, cb) = stops[index]
        let t = (share - a) / max(b - a, 0.0001)
        return t < 0.5 ? ca : cb
    }
    return CardColor.hot
}

private func zoneColour(_ zone: Int) -> Color {
    zone >= 1 ? CardColor.zones[min(zone, 5) - 1] : CardColor.slate
}

/// What sits behind a card: as designed, plain dark, plain light, or nothing (to lay over a photo).
enum ShareBackground: String, CaseIterable, Identifiable {
    case original, dark, light, clear
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .dark: return "Dark"
        case .light: return "Light"
        case .clear: return "See-through"
        }
    }
}

/// The text colours for a card's background.
struct SharePalette {
    enum Tone { case dark, light, volt }
    var tone: Tone
    var fg: Color {
        switch tone {
        case .dark: return CardColor.ink
        case .light: return Color(white: 0.1)
        case .volt: return CardColor.onVolt
        }
    }
    var fg2: Color {
        switch tone {
        case .dark: return CardColor.inkSecondary
        case .light: return Color(white: 0.42)
        case .volt: return CardColor.onVolt.opacity(0.7)
        }
    }
    /// Volt on dark; black on light, where volt can't be read.
    var accent: Color { tone == .dark ? CardColor.volt : fg }
}

private struct SharePaletteKey: EnvironmentKey { static let defaultValue = SharePalette(tone: .dark) }
extension EnvironmentValues {
    var sharePalette: SharePalette {
        get { self[SharePaletteKey.self] }
        set { self[SharePaletteKey.self] = newValue }
    }
}

/// The Kinetix logo in one colour.
private struct Logo: View {
    var colour: Color?
    var height: CGFloat = 14
    @Environment(\.sharePalette) private var palette
    var body: some View { CardWordmark(height: height, colour: colour ?? palette.accent) }
}

private struct Label2: View {
    let text: String
    var colour: Color?
    var size: CGFloat = 11
    @Environment(\.sharePalette) private var palette
    var body: some View { Text(text.uppercased()).font(CardFont.label(size)).tracking(1.6).foregroundStyle(colour ?? palette.fg2) }
}

private struct Big: View {
    let text: String
    var size: CGFloat
    var colour: Color?
    @Environment(\.sharePalette) private var palette
    var body: some View {
        Text(text).font(CardFont.condensed(size)).monospacedDigit().foregroundStyle(colour ?? palette.fg).lineLimit(1).minimumScaleFactor(0.5)
    }
}

// MARK: - The designs

/// One design for one run. Cards fill 360 × 640; stickers are see-through.
struct ShareDesignView: View {
    let design: ShareDesign
    let story: RunStory
    var photo: UIImage?
    var note = ""
    var raceName = ""
    var bib = ""
    /// Stickers: dark text for light photos.
    var darkText = false
    /// Cards: what sits behind.
    var background: ShareBackground = .original

    static let cardSize = CGSize(width: 360, height: 640)
    static let landscapeSize = CGSize(width: 640, height: 400)

    private var ink: Color { darkText ? CardColor.onVolt : .white }
    private var shadow: Color { darkText ? .clear : .black.opacity(0.55) }

    var body: some View {
        Group {
            switch design {
            case .minimalRoute: minimalRoute
            case .neonRoute: neonRoute
            case .paceHeat: paceHeat
            case .splitsSkyline: splitsSkyline
            case .bigType: bigType
            case .kmMarkers: kmMarkers
            case .heartRoute: heartRoute
            case .departureBoard: departureBoard
            case .intervalBlocks: intervalBlocks
            case .heartbeat: heartbeat
            case .beatPerKm: beatPerKm
            case .contourMap: contourMap
            case .speedo: speedo
            case .raceBib: raceBib
            case .passportStamp: passportStamp
            case .receipt: receipt
            case .boardingPass: boardingPass
            case .diary: diary
            case .polaroids: polaroids
            case .raceDay: raceDay
            case .statsStack: statsStack
            case .routeStatsRow: routeStatsRow
            case .bigCorner: bigCorner
            case .roundBadge: roundBadge
            case .paceRoute: paceRouteSticker
            case .splitsBars: splitsBars
            case .hillProfile: hillProfile
            case .sideColumn: sideColumn
            case .shadedStrip: shadedStrip
            case .verticalLine: verticalLine
            case .baselineRow: baselineRow
            case .headlineCorner: headlineCorner
            case .ruledColumn: ruledColumn
            }
        }
        .environment(\.colorScheme, .dark)
    }

    /// How the card is drawn when shown as designed.
    private var nativeTone: SharePalette.Tone {
        switch design {
        case .minimalRoute, .passportStamp, .diary: return .light
        case .bigType: return .volt
        default: return .dark
        }
    }

    private var palette: SharePalette {
        switch background {
        case .original: return SharePalette(tone: nativeTone)
        case .light: return SharePalette(tone: .light)
        case .dark, .clear: return SharePalette(tone: .dark)
        }
    }

    private var fg: Color { palette.fg }
    private var fg2: Color { palette.fg2 }
    private var accent: Color { palette.accent }
    private var isLight: Bool { palette.tone != .dark }

    /// A 360 × 640 card. `original` is its designed background; the background switch can
    /// swap it for plain dark, plain light or nothing. Paper objects (bib, receipt, ticket,
    /// Polaroids) keep their own colours on any background.
    private func card<Content: View>(_ original: Color, @ViewBuilder _ content: () -> Content) -> some View {
        let backdrop: Color = switch background {
        case .original: original
        case .dark: CardColor.surface
        case .light: Color(red: 0.957, green: 0.945, blue: 0.918)
        case .clear: .clear
        }
        return ZStack(alignment: .topLeading) {
            backdrop
            content()
                .shadow(color: background == .clear ? .black.opacity(0.5) : .clear, radius: 4, y: 1)
        }
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .clipped()
        .environment(\.sharePalette, palette)
    }

    private var threeStats: [(String, String)] {
        [("Distance", "\(story.distanceShort) \(story.unitLabel)"), ("Pace", story.paceText), ("Time", story.timeText)]
    }

    // MARK: Run data cards

    private var minimalRoute: some View {
        card(Color(red: 0.957, green: 0.945, blue: 0.918)) {
            RouteShape(route: story.route)
                .stroke(fg, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .padding(.horizontal, 48).padding(.top, 70).padding(.bottom, 190)
            VStack(alignment: .leading, spacing: 6) {
                HStack { Spacer(); Logo(colour: fg2) }
                Spacer()
                Big(text: "\(story.distanceText) \(story.unitLabel.uppercased())", size: 62)
                Text("\(story.timeText) · \(story.paceText) \(story.paceUnit) · \(story.dateText)")
                    .font(CardFont.text(15, .medium)).foregroundStyle(fg2)
            }
            .padding(28)
        }
    }

    private var neonRoute: some View {
        card(CardColor.ground) {
            RadialGradient(colors: [accent.opacity(isLight ? 0 : 0.14), .clear], center: .center, startRadius: 20, endRadius: 320)
            ZStack {
                RouteShape(route: story.route).stroke(accent, lineWidth: 12).blur(radius: 9).opacity(isLight ? 0.25 : 0.7)
                RouteShape(route: story.route).stroke(isLight ? fg : Color(red: 0.94, green: 1, blue: 0.69), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            }
            .padding(.horizontal, 56).padding(.top, 90).padding(.bottom, 170)
            VStack(alignment: .leading) {
                Logo()
                Spacer()
                HStack(alignment: .bottom) {
                    ForEach(Array(threeStats.enumerated()), id: \.offset) { index, stat in
                        VStack(alignment: .leading, spacing: 2) {
                            Label2(text: stat.0)
                            Big(text: index == 0 ? story.distanceText : stat.1, size: 40, colour: index == 0 ? accent : fg)
                        }
                        if index < 2 { Spacer() }
                    }
                }
            }
            .padding(26)
        }
    }

    private var paceHeat: some View {
        card(CardColor.surface) {
            ColouredRoute(route: story.route, colour: { paceColour(pick(story.routePaceShares, $0) ?? 0.5) }, lineWidth: 7)
                .padding(.horizontal, 44).padding(.top, 110).padding(.bottom, 150)
            VStack(alignment: .leading, spacing: 4) {
                Label2(text: "Pace map")
                Big(text: story.title.uppercased(), size: 30)
                Spacer()
                LinearGradient(colors: [CardColor.run, CardColor.good, CardColor.warn, CardColor.hot], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 10).clipShape(Capsule())
                HStack {
                    Text("\(story.slowestPace.map { Units.formatPace(Pace(secondsPerKm: $0), units: story.units) } ?? "") slowest")
                    Spacer()
                    Text("\(story.fastestPace.map { Units.formatPace(Pace(secondsPerKm: $0), units: story.units) } ?? "") fastest")
                }
                .font(CardFont.text(13, .semiBold)).foregroundStyle(fg2)
                Logo().padding(.top, 8)
            }
            .padding(26)
        }
    }

    private var splitBars: some View {
        let seconds = story.splits.map(\.durationSeconds)
        let fastest = seconds.min() ?? 1, slowest = seconds.max() ?? 1
        return GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: max(2, min(8, proxy.size.width / CGFloat(max(seconds.count, 1)) * 0.2))) {
                ForEach(Array(seconds.enumerated()), id: \.offset) { _, value in
                    let share = slowest > fastest ? 0.45 + 0.55 * (slowest - value) / (slowest - fastest) : 0.8
                    RoundedRectangle(cornerRadius: 5)
                        .fill(value == fastest ? (isLight ? CardColor.hot : CardColor.volt) : CardColor.run)
                        .frame(height: proxy.size.height * share)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var negativeSplit: Bool {
        let s = story.splits.map(\.durationSeconds)
        guard s.count >= 2 else { return false }
        let half = s.count / 2
        return s.suffix(s.count - half).reduce(0, +) / Double(s.count - half) < s.prefix(half).reduce(0, +) / Double(half)
    }

    private var splitsSkyline: some View {
        card(CardColor.ground) {
            VStack(alignment: .leading, spacing: 8) {
                Label2(text: "Splits")
                Big(text: "\(story.distanceShort) \(story.unitLabel.uppercased()) · \(story.timeText)", size: 38)
                splitBars.padding(.top, 20)
                HStack {
                    Text("1"); Spacer(); Text("\(story.splits.count)")
                }
                .font(CardFont.text(12, .semiBold)).foregroundStyle(fg2)
                HStack(spacing: 6) {
                    if negativeSplit { Text("Negative split").foregroundStyle(accent) }
                    Text("fastest \(Units.formatMinutesSeconds(story.splits.map(\.durationSeconds).min() ?? 0))")
                        .foregroundStyle(fg2)
                    Spacer()
                    Logo()
                }
                .font(CardFont.text(14, .semiBold))
            }
            .padding(26)
        }
    }

    private var bigType: some View {
        card(CardColor.volt) {
            VStack(alignment: .leading, spacing: 0) {
                Logo(colour: fg)
                Text(story.distanceText).font(CardFont.condensed(190)).lineLimit(1).minimumScaleFactor(0.4).padding(.top, 28)
                Text(story.units == .metric ? "KILOMETRES" : "MILES").font(CardFont.condensed(58)).lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                Rectangle().frame(height: 2.5)
                HStack {
                    Big(text: story.timeText, size: 32)
                    Spacer()
                    Big(text: "\(story.paceText)\(story.paceUnit.uppercased())", size: 32)
                    if let hr = story.averageHeartRate {
                        Spacer()
                        Big(text: "\(Int(hr))♥", size: 32)
                    }
                }
                .padding(.top, 10)
            }
            .foregroundStyle(fg)
            .padding(26)
        }
    }

    /// Where each km (or mile) was reached along the route.
    private func splitPoints(in rect: CGRect) -> [CGPoint] {
        let points = project(story.route, in: rect)
        guard points.count > 1 else { return [] }
        let unit = story.units == .metric ? 1000.0 : Units.metersPerMile
        var result: [CGPoint] = []
        var total = 0.0, next = unit
        for i in 1..<story.route.count {
            total += Geo.distance(story.route[i - 1].latitude, story.route[i - 1].longitude, story.route[i].latitude, story.route[i].longitude)
            if total >= next { result.append(points[i]); next += unit }
        }
        return result
    }

    private var kmMarkers: some View {
        card(CardColor.surface) {
            let rect = CGRect(x: 44, y: 70, width: 272, height: 380)
            RouteShape(route: story.route).stroke(CardColor.run, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
            ForEach(Array(splitPoints(in: CGRect(origin: .zero, size: rect.size)).prefix(30).enumerated()), id: \.offset) { index, point in
                Text("\(index + 1)").font(CardFont.condensed(13)).foregroundStyle(CardColor.onVolt)
                    .frame(width: 24, height: 24).background(CardColor.volt, in: Circle())
                    .position(x: rect.minX + point.x, y: rect.minY + point.y)
            }
            VStack(alignment: .leading) {
                Logo()
                Spacer()
                let shown = Array(story.splits.prefix(10))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 8) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, split in
                        VStack(spacing: 0) {
                            Text("\(index + 1)").font(CardFont.label(11)).foregroundStyle(isLight ? fg2 : CardColor.volt)
                            Big(text: Units.formatMinutesSeconds(split.durationSeconds), size: 21)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private var heartRoute: some View {
        card(CardColor.ground) {
            ColouredRoute(route: story.route, colour: { zoneColour(pick(story.routeZones, $0) ?? 0) }, lineWidth: 7)
                .padding(.horizontal, 44).padding(.top, 110).padding(.bottom, 170)
            VStack(alignment: .leading, spacing: 4) {
                Label2(text: "Heart map")
                Big(text: "WHERE IT GOT HARD", size: 30)
                Spacer()
                zoneBar
                Big(text: "Avg \(story.averageHeartRate.map { "\(Int($0))" } ?? "–") · Max \(story.maxHeartRate.map { "\(Int($0))" } ?? "–")", size: 26)
                    .padding(.top, 8)
            }
            .padding(26)
        }
    }

    private var zoneBar: some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                let total = max(story.zoneSeconds.reduce(0, +), 1)
                HStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { zone in
                        zoneColour(zone + 1).frame(width: proxy.size.width * (pick(story.zoneSeconds, zone) ?? 0) / total)
                    }
                }
            }
            .frame(height: 10).clipShape(Capsule())
            HStack { ForEach(1...5, id: \.self) { Text("Z\($0)"); if $0 < 5 { Spacer() } } }
                .font(CardFont.text(11, .semiBold)).foregroundStyle(fg2)
        }
    }

    private var departureBoard: some View {
        let seconds = story.splits.map(\.durationSeconds)
        let average = seconds.reduce(0, +) / Double(max(seconds.count, 1))
        let fastest = seconds.min() ?? 0
        let amber = isLight ? Color(red: 0.72, green: 0.45, blue: 0) : Color(red: 1, green: 0.76, blue: 0.24)
        return card(Color(white: 0.045)) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label2(text: "Departures", colour: amber)
                    Label2(text: "· \(story.start.formatted(.dateTime.weekday(.wide).hour().minute()))")
                }
                HStack { Label2(text: story.splitUnit).frame(width: 52, alignment: .leading); Label2(text: "Pace"); Spacer(); Label2(text: "Status") }
                    .padding(.top, 6)
                ForEach(Array(story.splits.prefix(12).enumerated()), id: \.offset) { index, split in
                    let value = split.durationSeconds
                    let status = value == fastest ? ("EXPRESS", accent) : value < average - 3 ? ("EARLY", CardColor.good)
                        : value > average + 3 ? ("DELAYED", CardColor.hot) : ("ON TIME", amber)
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", index + 1)).font(.system(size: 19, weight: .semibold, design: .monospaced))
                            .frame(width: 44).padding(.vertical, 3).background(fg.opacity(0.1), in: RoundedRectangle(cornerRadius: 3))
                        Text(Units.formatMinutesSeconds(value)).font(.system(size: 19, weight: .semibold, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(fg.opacity(0.1), in: RoundedRectangle(cornerRadius: 3))
                        Text(status.0).font(CardFont.text(11, .bold)).foregroundStyle(status.1).frame(width: 64, alignment: .trailing)
                    }
                    .foregroundStyle(value == fastest ? accent : amber)
                }
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label2(text: "Arrived")
                        Text(story.timeText).font(.system(size: 28, weight: .semibold, design: .monospaced)).foregroundStyle(amber)
                    }
                    Spacer()
                    Logo()
                }
            }
            .padding(22)
        }
    }

    private var intervalBlocks: some View {
        let reps = story.reps
        let paces = reps.map(\.pace.secondsPerKm)
        let low = (paces.min() ?? 0) * 0.97, high = (paces.max() ?? 1) * 1.03
        let onTarget = reps.filter(\.inRange).count
        return card(CardColor.surface) {
            VStack(alignment: .leading, spacing: 8) {
                Label2(text: "Intervals · \(reps.count) reps")
                Big(text: "\(onTarget) OF \(reps.count) ON TARGET", size: 32)
                GeometryReader { proxy in
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(Array(reps.prefix(16).enumerated()), id: \.offset) { _, rep in
                            let share = high > low ? 0.35 + 0.65 * (high - rep.pace.secondsPerKm) / (high - low) : 0.7
                            VStack(spacing: 4) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 5).fill(rep.inRange ? CardColor.good : CardColor.warn)
                                    .frame(height: (proxy.size.height - 22) * share)
                                Text(Units.formatPace(rep.pace, units: story.units)).font(CardFont.text(10, .semiBold))
                                    .foregroundStyle(fg2).lineLimit(1).minimumScaleFactor(0.6)
                            }
                        }
                    }
                }
                .padding(.top, 16)
                if let target = story.repTarget { Text("Target \(target)").font(CardFont.text(13)).foregroundStyle(fg2) }
                HStack { Spacer(); Logo() }
            }
            .padding(26)
        }
    }

    private func hrColour(_ bpm: Double) -> Color {
        story.zones == nil ? CardColor.hot : zoneColour(max(story.zone(for: bpm), 1))
    }

    /// Your real heart rate across the run, coloured by zone, with the peak marked.
    private var heartbeat: some View {
        card(CardColor.ground) {
            VStack(alignment: .leading, spacing: 2) {
                Label2(text: "Heartbeat")
                Big(text: story.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "–", size: 96, colour: CardColor.hot)
                Label2(text: "avg bpm")
                Spacer()
                HeartTrace(samples: story.heartSamples, duration: story.durationSeconds, splits: story.splits,
                           colour: hrColour, labelColour: fg, tickColour: fg2)
                    .frame(height: 190)
                Spacer()
                HStack {
                    Big(text: "\(story.distanceShort) \(story.unitLabel.uppercased())", size: 28)
                    Spacer()
                    Big(text: story.timeText, size: 28)
                    Spacer()
                    Logo()
                }
            }
            .padding(26)
        }
    }

    /// Each km's (or mile's) average heart rate, one heartbeat each.
    private var beatPerKm: some View {
        let values = BeatStrip.beats(from: story.splits)
        return card(CardColor.ground) {
            VStack(alignment: .leading, spacing: 2) {
                Label2(text: "Heart rate by \(story.units == .metric ? "km" : "mile")")
                Big(text: "MAX \(story.maxHeartRate.map { "\(Int($0.rounded()))" } ?? "\(Int(values.compactMap { $0.bpm }.max() ?? 0))") BPM", size: 34)
                Spacer()
                BeatStrip(values: values, unit: story.splitUnit, colour: hrColour, tickColour: fg2)
                    .frame(height: 220)
                Spacer()
                HStack {
                    Big(text: "\(story.distanceShort) \(story.unitLabel.uppercased()) · \(story.timeText)", size: 28)
                    Spacer()
                    Logo()
                }
            }
            .padding(26)
        }
    }

    private var contourMap: some View {
        let paper = Color(red: 0.08, green: 0.07, blue: 0.05)
        let line = isLight ? Color(white: 0.75) : Color(red: 0.36, green: 0.33, blue: 0.25)
        let cream = isLight ? fg : Color(red: 0.96, green: 0.92, blue: 0.83)
        return card(paper) {
            ZStack {
                ForEach(1..<9, id: \.self) { ring in
                    Ellipse().stroke(line, lineWidth: 1)
                        .frame(width: CGFloat(ring) * 52, height: CGFloat(ring) * 44)
                        .offset(x: 30, y: -40)
                }
            }
            .frame(width: 360, height: 640)
            RouteShape(route: story.route).stroke(Color(red: 1, green: 0.54, blue: 0.24), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .padding(.horizontal, 48).padding(.top, 110).padding(.bottom, 150)
            VStack(alignment: .leading, spacing: 4) {
                Label2(text: "\(story.runType) · \(story.elevationGain.map { DisplayFormat(units: story.units).elevation($0) } ?? "") up",
                       colour: isLight ? fg2 : Color(red: 0.79, green: 0.73, blue: 0.58))
                Big(text: (story.place ?? story.title).uppercased(), size: 30, colour: cream)
                Spacer()
                HStack {
                    Big(text: "\(story.distanceShort) \(story.unitLabel.uppercased())", size: 28, colour: cream)
                    Spacer()
                    Big(text: story.timeText, size: 28, colour: cream)
                }
            }
            .padding(26)
        }
    }

    private var speedo: some View {
        let pace = story.averagePace?.secondsPerKm ?? 360
        // 7:00/km (empty) to 3:30/km (full).
        let share = min(max((420 - pace) / 210, 0.04), 1)
        return card(CardColor.surface) {
            VStack(spacing: 10) {
                HStack { Label2(text: "Average pace"); Spacer(); Logo() }
                Spacer()
                ZStack {
                    Circle().trim(from: 0, to: 0.75).stroke(fg.opacity(0.15), style: StrokeStyle(lineWidth: 20, lineCap: .round))
                        .rotationEffect(.degrees(135))
                    Circle().trim(from: 0, to: 0.75 * share).stroke(isLight ? CardColor.good : CardColor.volt, style: StrokeStyle(lineWidth: 20, lineCap: .round))
                        .rotationEffect(.degrees(135))
                    VStack(spacing: 0) {
                        Big(text: story.paceText, size: 72)
                        Label2(text: story.units == .metric ? "per km" : "per mile", size: 14)
                    }
                }
                .frame(width: 250, height: 250)
                HStack { Text("Easy"); Spacer(); Text("Flat out") }.font(CardFont.text(13, .semiBold)).foregroundStyle(fg2)
                    .padding(.horizontal, 30)
                Spacer()
                HStack {
                    Big(text: "\(story.distanceShort) \(story.unitLabel.uppercased())", size: 30)
                    Spacer()
                    Big(text: story.timeText, size: 30)
                }
            }
            .padding(26)
        }
    }

    // MARK: Story cards

    private var raceBib: some View {
        card(Color(white: 0.16)) {
            VStack(spacing: 0) {
                Text("\(story.title) · KINETIX".uppercased()).font(CardFont.label(12)).tracking(1.6)
                    .frame(maxWidth: .infinity).padding(.vertical, 8).background(CardColor.volt)
                    .padding(.top, 34)
                Big(text: story.distanceShort, size: 120, colour: CardColor.onVolt).padding(.top, 10)
                Label2(text: story.units == .metric ? "kilometres" : "miles", colour: Color(white: 0.35), size: 13)
                HStack {
                    Big(text: story.timeText, size: 30, colour: CardColor.onVolt)
                    Spacer()
                    Big(text: "\(story.paceText)\(story.paceUnit.uppercased())", size: 30, colour: CardColor.onVolt)
                }
                .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 34)
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topLeading) { pins }
            .padding(.horizontal, 30)
            .frame(maxHeight: .infinity)
        }
    }

    private var pins: some View {
        GeometryReader { proxy in
            let points = [CGPoint(x: 16, y: 16), CGPoint(x: proxy.size.width - 16, y: 16),
                          CGPoint(x: 16, y: proxy.size.height - 16), CGPoint(x: proxy.size.width - 16, y: proxy.size.height - 16)]
            ForEach(points.indices, id: \.self) { index in
                Circle().fill(Color(white: 0.16)).frame(width: 13, height: 13).position(points[index])
            }
        }
    }

    private var passportStamp: some View {
        let wine = isLight ? Color(red: 0.48, green: 0.12, blue: 0.17) : fg
        let navy = isLight ? Color(red: 0.12, green: 0.29, blue: 0.48) : accent
        return card(Color(red: 0.93, green: 0.9, blue: 0.84)) {
            VStack(spacing: 2) {
                Text((story.place ?? story.title).uppercased()).font(CardFont.label(15)).tracking(2)
                Big(text: "\(story.distanceShort)\(story.units == .metric ? "K" : " MI")", size: 64, colour: wine)
                Text(story.start.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year())).font(CardFont.label(14)).tracking(2)
                RouteShape(route: story.route).stroke(wine, lineWidth: 2.5).frame(width: 60, height: 60).padding(.top, 4)
            }
            .foregroundStyle(wine)
            .frame(width: 230, height: 230)
            .overlay(Circle().strokeBorder(wine, lineWidth: 4)).overlay(Circle().strokeBorder(wine, lineWidth: 1.5).padding(8))
            .rotationEffect(.degrees(-10))
            .position(x: 180, y: 230)
            VStack(spacing: 0) {
                Label2(text: "Pace", colour: navy, size: 12)
                Big(text: "\(story.paceText)\(story.paceUnit)", size: 30, colour: navy)
            }
            .frame(width: 150, height: 80)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(navy, lineWidth: 3))
            .rotationEffect(.degrees(6))
            .position(x: 120, y: 450)
            Logo(colour: wine.opacity(0.6)).position(x: 290, y: 610)
        }
    }

    private var receipt: some View {
        card(Color(white: 0.16)) {
            VStack(alignment: .leading, spacing: 3) {
                Text("KINETIX RUN CO.").font(.system(size: 15, weight: .bold, design: .monospaced)).frame(maxWidth: .infinity)
                Text(story.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()).uppercased())
                    .frame(maxWidth: .infinity)
                dashes
                ForEach(Array(story.splits.prefix(15).enumerated()), id: \.offset) { index, split in
                    row("\(story.splitUnit) \(index + 1)", Units.formatMinutesSeconds(split.durationSeconds))
                }
                if story.splits.count > 15 { row("…", "") }
                dashes
                row("TOTAL \(story.distanceText) \(story.unitLabel.uppercased())", story.timeText).font(.system(size: 13, weight: .bold, design: .monospaced))
                row("AVG PACE", story.paceText)
                if let hr = story.averageHeartRate { row("AVG HR", "\(Int(hr))") }
                if let gain = story.elevationGain { row("CLIMB", DisplayFormat(units: story.units).elevation(gain).uppercased()) }
                row("EFFORT", "\(Int(story.effort))/10")
                dashes
                Text("THANK YOU FOR RUNNING").frame(maxWidth: .infinity)
                Text("|||| ||| | |||| || ||| |").font(.system(size: 26, design: .monospaced)).frame(maxWidth: .infinity)
            }
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(Color(white: 0.13))
            .padding(18)
            .background(Color(red: 0.98, green: 0.98, blue: 0.96))
            .padding(.horizontal, 34)
            .frame(maxHeight: .infinity)
        }
    }

    private var dashes: some View { Text(String(repeating: "-", count: 30)).lineLimit(1).minimumScaleFactor(0.5) }

    private func row(_ left: String, _ right: String) -> some View {
        HStack { Text(left); Spacer(); Text(right) }
    }

    private var boardingPass: some View {
        let topZone = (story.zoneSeconds.indices.max { story.zoneSeconds[$0] < story.zoneSeconds[$1] }).map { $0 + 1 }
        return card(Color(white: 0.16)) {
            VStack(spacing: 0) {
                HStack { Logo(height: 13); Text("AIR").font(CardFont.label(12)).tracking(2).foregroundStyle(CardColor.volt); Spacer()
                    Text("BOARDING PASS").font(CardFont.label(12)).tracking(2).foregroundStyle(CardColor.volt) }
                    .padding(14).background(CardColor.ground)
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Big(text: "HOM", size: 46, colour: CardColor.onVolt)
                        Text("Home · \(story.start.formatted(date: .omitted, time: .shortened))").font(CardFont.text(11)).foregroundStyle(.gray)
                    }
                    Spacer()
                    Image(systemName: "figure.run").font(.system(size: 22)).foregroundStyle(CardColor.onVolt)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Big(text: "HOM", size: 46, colour: CardColor.onVolt)
                        Text("Home · \(story.end.formatted(date: .omitted, time: .shortened))").font(CardFont.text(11)).foregroundStyle(.gray)
                    }
                }
                .padding(16)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 10) {
                    passField("Distance", "\(story.distanceShort) \(story.unitLabel)")
                    passField("Flight time", story.timeText)
                    passField("Speed", story.paceText)
                    passField("Class", story.runType)
                    passField("Gate", topZone.map { "Zone \($0)" } ?? "Open")
                    passField("Seat", "Legs")
                }
                .padding(.horizontal, 16)
                Rectangle().fill(Color.gray.opacity(0.4)).frame(height: 1.5).padding(.top, 16)
                Text("||| || |||| | ||| || |||| ||").font(.system(size: 30, design: .monospaced)).foregroundStyle(CardColor.onVolt)
                    .padding(.vertical, 12)
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 22)
            .frame(maxHeight: .infinity)
        }
    }

    private func passField(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label2(text: label, colour: .gray, size: 10)
            Big(text: value.uppercased(), size: 20, colour: CardColor.onVolt)
        }
    }

    private var diaryLines: [String] {
        let typed = note.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        if !typed.isEmpty { return Array(typed.prefix(7)) }
        var lines = ["\(story.title), \(story.distanceShort) \(story.unitLabel)."]
        if let fastest = story.splits.enumerated().min(by: { $0.element.durationSeconds < $1.element.durationSeconds }) {
            lines.append("Fastest \(story.splitUnit.lowercased()): \(fastest.offset + 1), \(Units.formatMinutesSeconds(fastest.element.durationSeconds)).")
        }
        if let hr = story.averageHeartRate { lines.append("Heart rate \(Int(hr)) on average.") }
        lines.append("Feeling: \(Int(story.effort))/10")
        return lines
    }

    private var diary: some View {
        let paper = Color(red: 0.98, green: 0.97, blue: 0.93)
        let ink = isLight ? Color(white: 0.17) : fg
        return card(paper) {
            VStack(spacing: 0) { ForEach(0..<26, id: \.self) { _ in Color.clear.frame(height: 23); Rectangle().fill(Color(red: 0.62, green: 0.72, blue: 0.84).opacity(0.3)).frame(height: 1) } }
            Rectangle().fill(Color(red: 0.91, green: 0.63, blue: 0.63)).frame(width: 1.5).padding(.leading, 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(story.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.custom("Georgia-BoldItalic", fixedSize: 28)).padding(.bottom, 8)
                ForEach(diaryLines, id: \.self) { line in
                    Text(line).font(.custom("Georgia-Italic", fixedSize: 16)).frame(height: 24, alignment: .bottom)
                }
                Text("\(story.timeText) · \(story.paceText)\(story.paceUnit.uppercased())")
                    .font(CardFont.condensed(17)).padding(.horizontal, 10).padding(.vertical, 4).foregroundStyle(CardColor.onVolt).background(CardColor.volt)
                    .rotationEffect(.degrees(-4)).padding(.top, 16)
                Spacer()
                HStack { Spacer(); RouteShape(route: story.route).stroke(ink, lineWidth: 2.5).frame(width: 90, height: 90).rotationEffect(.degrees(8)) }
            }
            .foregroundStyle(ink)
            .padding(.leading, 56).padding(.trailing, 24).padding(.vertical, 30)
        }
    }

    private var polaroids: some View {
        card(Color(white: 0.16)) {
            polaroid(caption: photo == nil ? "Add your photo" : story.dateText) {
                if let photo { Image(uiImage: photo).resizable().scaledToFill() } else {
                    LinearGradient(colors: [Color(white: 0.45), Color(white: 0.25)], startPoint: .top, endPoint: .bottom)
                }
            }
            .rotationEffect(.degrees(-7)).position(x: 150, y: 220)
            polaroid(caption: "\(story.title) · \(story.timeText)") {
                ZStack {
                    CardColor.surface
                    VStack(spacing: 8) {
                        RouteShape(route: story.route).stroke(CardColor.volt, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                            .frame(width: 110, height: 110)
                        Big(text: "\(story.distanceShort) \(story.unitLabel.uppercased())", size: 32)
                    }
                }
            }
            .rotationEffect(.degrees(5)).position(x: 210, y: 430)
        }
    }

    private func polaroid<Content: View>(caption: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content().frame(width: 200, height: 200).clipped()
            Text(caption).font(.custom("Georgia-Italic", fixedSize: 15)).foregroundStyle(Color(white: 0.2)).lineLimit(1)
        }
        .padding(12).padding(.bottom, 6)
        .background(Color.white)
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
    }

    private var raceDay: some View {
        let gold = (light: Color(red: 1, green: 0.95, blue: 0.69), main: Color(red: 0.95, green: 0.76, blue: 0.24), dark: Color(red: 0.65, green: 0.47, blue: 0.04))
        return card(CardColor.ground) {
            RadialGradient(colors: [gold.main.opacity(0.25), .clear], center: UnitPoint(x: 0.5, y: 0.35), startRadius: 10, endRadius: 330)
            VStack(spacing: 0) {
                VStack(spacing: 2) {
                    Text((raceName.isEmpty ? story.title : raceName).uppercased()).font(CardFont.label(12)).tracking(1.6)
                        .frame(maxWidth: .infinity).padding(.vertical, 5).background(CardColor.volt)
                    Big(text: bib.isEmpty ? story.distanceShort + (story.units == .metric ? "K" : "MI") : bib, size: 66, colour: CardColor.onVolt)
                        .padding(.bottom, 8)
                }
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(width: 210).rotationEffect(.degrees(-4))
                LinearGradient(colors: [CardColor.run, CardColor.lift], startPoint: .top, endPoint: .bottom).frame(width: 5, height: 60)
                ZStack {
                    Circle().fill(RadialGradient(colors: [gold.light, gold.main, gold.dark], center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: 80))
                        .shadow(color: gold.main.opacity(0.5), radius: 20)
                    VStack(spacing: 0) {
                        Label2(text: "Finisher", colour: Color(red: 0.23, green: 0.16, blue: 0), size: 12)
                        Big(text: story.timeText, size: 40, colour: Color(red: 0.23, green: 0.16, blue: 0))
                    }
                }
                .frame(width: 150, height: 150)
                Spacer()
                // Only the medal shows a time, so the card never shows two different ones (a 5K best
                // inside a slightly longer run is faster than the whole run).
                if let best = story.newBest {
                    Big(text: best.uppercased(), size: 24, colour: accent)
                }
                Big(text: "\(story.distanceText) \(story.unitLabel.uppercased()) · \(story.paceText)\(story.paceUnit.uppercased())", size: 24)
                Logo().padding(.top, 10)
            }
            .padding(.top, 40).padding(.bottom, 26).padding(.horizontal, 24)
        }
    }

    // MARK: Stickers on a photo

    private func sticker<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(ink)
            .shadow(color: shadow, radius: 4, y: 1)
            .padding(24)
            .frame(width: Self.cardSize.width)
    }

    private var stickerLabel: Color { darkText ? CardColor.onVolt.opacity(0.75) : Color.white.opacity(0.85) }

    private var statsStack: some View {
        sticker {
            VStack(spacing: 12) {
                ForEach(Array(threeStats.enumerated()), id: \.offset) { _, stat in
                    VStack(spacing: 0) {
                        Label2(text: stat.0, colour: stickerLabel, size: 13)
                        Big(text: stat.0 == "Pace" ? "\(stat.1) \(story.paceUnit)" : stat.1, size: 52, colour: ink)
                    }
                }
                Logo(colour: ink, height: 18).padding(.top, 4)
            }
        }
    }

    private var routeStatsRow: some View {
        sticker {
            VStack(spacing: 14) {
                RouteShape(route: story.route).stroke(CardColor.volt, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .frame(width: 150, height: 150)
                HStack(spacing: 22) {
                    ForEach(Array(threeStats.enumerated()), id: \.offset) { _, stat in
                        VStack(spacing: 0) { Label2(text: stat.0, colour: stickerLabel); Big(text: stat.1, size: 30, colour: ink) }
                    }
                }
            }
        }
    }

    private var bigCorner: some View {
        sticker {
            VStack(alignment: .leading, spacing: 0) {
                Big(text: story.distanceShort, size: 110, colour: ink)
                Text(story.units == .metric ? "KILOMETRES" : "MILES").font(CardFont.condensed(30)).tracking(2)
                Text("\(story.timeText) · \(story.paceText)\(story.paceUnit)").font(CardFont.text(16, .semiBold)).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var roundBadge: some View {
        sticker {
            VStack(spacing: 2) {
                Label2(text: story.title, colour: stickerLabel, size: 11)
                Big(text: "\(story.distanceShort)\(story.units == .metric ? "K" : "MI")", size: 58, colour: ink)
                Big(text: story.timeText, size: 20, colour: ink)
                Logo(colour: ink, height: 11).padding(.top, 4)
            }
            .frame(width: 200, height: 200)
            .overlay(Circle().strokeBorder(ink, lineWidth: 4))
            .overlay(Circle().strokeBorder(ink.opacity(0.35), lineWidth: 8).padding(6))
        }
    }

    private var paceRouteSticker: some View {
        sticker {
            VStack(spacing: 14) {
                ColouredRoute(route: story.route, colour: { paceColour(pick(story.routePaceShares, $0) ?? 0.5) }, lineWidth: 6)
                    .frame(width: 180, height: 200)
                Big(text: "\(story.distanceShort) \(story.unitLabel) · \(story.timeText)", size: 36, colour: ink)
            }
        }
    }

    private var splitsBars: some View {
        sticker {
            VStack(alignment: .leading, spacing: 8) {
                Label2(text: "Splits", colour: stickerLabel)
                let seconds = story.splits.map(\.durationSeconds)
                let fastest = seconds.min() ?? 1, slowest = seconds.max() ?? 1
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(Array(seconds.prefix(26).enumerated()), id: \.offset) { _, value in
                        RoundedRectangle(cornerRadius: 3).fill(value == fastest ? CardColor.volt : ink)
                            .frame(height: 120 * (slowest > fastest ? 0.45 + 0.55 * (slowest - value) / (slowest - fastest) : 0.8))
                    }
                }
                .frame(height: 120, alignment: .bottom)
                Big(text: "\(story.distanceShort) \(story.unitLabel) · \(story.timeText)", size: 34, colour: ink)
                if negativeSplit { Text("Negative split").font(CardFont.text(14, .semiBold)) }
            }
        }
    }

    private var hillProfile: some View {
        sticker {
            VStack(spacing: 8) {
                ElevationLine(values: story.elevationProfile).stroke(ink, style: StrokeStyle(lineWidth: 3, lineJoin: .round)).frame(height: 80)
                HStack {
                    Big(text: "\(story.distanceShort) \(story.unitLabel)", size: 32, colour: ink)
                    Spacer()
                    Big(text: "↑ \(story.elevationGain.map { DisplayFormat(units: story.units).elevation($0) } ?? "–")", size: 32, colour: ink)
                }
            }
        }
    }

    // MARK: Stickers down the side of a landscape photo

    private func side<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(ink)
            .shadow(color: shadow, radius: 4, y: 1)
            .frame(width: Self.landscapeSize.width, height: Self.landscapeSize.height)
    }

    private func sideStat(_ label: String, _ value: String, size: CGFloat = 40, alignment: HorizontalAlignment = .trailing) -> some View {
        VStack(alignment: alignment, spacing: 0) { Label2(text: label, colour: stickerLabel); Big(text: value, size: size, colour: ink) }
    }

    private var sideColumn: some View {
        side {
            VStack(alignment: .trailing, spacing: 16) {
                sideStat("Distance", "\(story.distanceShort) \(story.unitLabel)")
                sideStat("Pace", "\(story.paceText) \(story.paceUnit)")
                sideStat("Time", story.timeText)
                Logo(colour: ink, height: 13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, 28)
        }
    }

    private var shadedStrip: some View {
        side {
            ZStack(alignment: .trailing) {
                LinearGradient(colors: [.clear, .black.opacity(darkText ? 0 : 0.55)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 200).frame(maxHeight: .infinity)
                VStack(alignment: .trailing, spacing: 0) {
                    Logo(colour: CardColor.volt, height: 13)
                    Spacer()
                    sideStat("km", story.distanceShort, size: 64)
                    Spacer()
                    sideStat("time", story.timeText, size: 30)
                    Spacer()
                    sideStat(story.units == .metric ? "per km" : "per mile", story.paceText, size: 30)
                    if let hr = story.averageHeartRate { Spacer(); sideStat("avg bpm", "\(Int(hr))", size: 30) }
                }
                .padding(.vertical, 28).padding(.trailing, 26)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private var verticalLine: some View {
        side {
            HStack {
                Text("\(story.distanceShort) \(story.unitLabel.uppercased()) · \(story.timeText) · \(story.paceText)\(story.paceUnit.uppercased())")
                    .font(CardFont.condensed(26)).tracking(3).fixedSize()
                    .rotationEffect(.degrees(-90))
                    .frame(width: 40)
                Spacer()
            }
            .padding(.leading, 18)
            .overlay(alignment: .bottomTrailing) { Logo(colour: ink, height: 12).padding(20) }
        }
    }

    private var baselineRow: some View {
        side {
            VStack {
                Spacer()
                Rectangle().fill(ink.opacity(0.7)).frame(height: 1)
                HStack(alignment: .bottom) {
                    sideStat("Distance", "\(story.distanceShort) \(story.unitLabel)", size: 32, alignment: .leading)
                    Spacer()
                    sideStat("Pace", story.paceText, size: 32, alignment: .leading)
                    Spacer()
                    sideStat("Time", story.timeText, size: 32, alignment: .leading)
                    if let gain = story.elevationGain {
                        Spacer()
                        sideStat("Elevation", DisplayFormat(units: story.units).elevation(gain), size: 32, alignment: .leading)
                    }
                    Spacer()
                    RouteShape(route: story.route).stroke(ink, lineWidth: 2.5).frame(width: 40, height: 50)
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, 26).padding(.bottom, 20)
        }
    }

    private var headlineCorner: some View {
        side {
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(story.start.formatted(.dateTime.weekday(.wide))) \(partOfDay)\(story.place.map { " · \($0)" } ?? "")")
                    .font(CardFont.text(15, .medium))
                Big(text: "\(story.distanceShort) \(story.unitLabel) in \(story.timeText)", size: 46, colour: ink)
                Spacer()
                RouteShape(route: story.route).stroke(CardColor.volt, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 70, height: 90)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(26)
        }
    }

    private var partOfDay: String {
        let hour = Calendar.current.component(.hour, from: story.start)
        return hour < 12 ? "morning" : hour < 17 ? "afternoon" : hour < 21 ? "evening" : "night"
    }

    private var ruledColumn: some View {
        side {
            HStack(spacing: 14) {
                Rectangle().fill(ink).frame(width: 2)
                VStack(alignment: .leading) {
                    sideStat(story.units == .metric ? "kilometres" : "miles", story.distanceShort, size: 36, alignment: .leading)
                    Spacer()
                    sideStat("time", story.timeText, size: 36, alignment: .leading)
                    Spacer()
                    sideStat(story.units == .metric ? "per km" : "per mile", story.paceText, size: 36, alignment: .leading)
                    Spacer()
                    Logo(colour: ink, height: 12)
                }
            }
            .frame(width: 150)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 26)
        }
    }
}

/// The heart rate over the run as a line coloured by zone, the peak marked, km (or mile) ticks below.
private struct HeartTrace: View {
    let samples: [HeartRateSample]
    let duration: Double
    let splits: [Split]
    let colour: (Double) -> Color
    let labelColour: Color
    let tickColour: Color

    /// Up to 240 points, each the average of its stretch (keeps the line smooth and quick to draw).
    private var points: [(t: Double, bpm: Double)] {
        let usable = samples.filter { $0.bpm > 40 && $0.bpm < 230 }
        guard !usable.isEmpty else { return [] }
        let size = max(1, usable.count / 240)
        return stride(from: 0, to: usable.count, by: size).map { start in
            let chunk = usable[start..<min(start + size, usable.count)]
            return (chunk.map(\.elapsed).reduce(0, +) / Double(chunk.count), chunk.map(\.bpm).reduce(0, +) / Double(chunk.count))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let line = points
            let total = max(duration, line.last?.t ?? 1, 1)
            let low = (line.map(\.bpm).min() ?? 100) - 4, high = (line.map(\.bpm).max() ?? 180) + 4
            let plotHeight = proxy.size.height - 22
            let place = { (p: (t: Double, bpm: Double)) in
                CGPoint(x: proxy.size.width * p.t / total, y: plotHeight * (1 - (p.bpm - low) / max(high - low, 1)))
            }
            let peak = line.max { $0.bpm < $1.bpm }
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    guard line.count > 1 else { return }
                    for index in 1..<line.count {
                        var path = Path()
                        path.move(to: place(line[index - 1]))
                        path.addLine(to: place(line[index]))
                        context.stroke(path, with: .color(colour(line[index].bpm)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
                if let peak {
                    let spot = place(peak)
                    Circle().fill(CardColor.hot).frame(width: 11, height: 11).overlay(Circle().stroke(.white, lineWidth: 2))
                        .position(spot)
                    Text("\(Int(peak.bpm.rounded())) PEAK").font(CardFont.condensed(16)).foregroundStyle(labelColour)
                        .fixedSize()
                        .position(x: min(max(spot.x, 40), proxy.size.width - 40), y: max(spot.y - 16, 8))
                }
                // A tick for each completed km (or mile).
                let ends = splits.indices.dropLast().map { i in splits[...i].map(\.durationSeconds).reduce(0, +) }
                ForEach(Array(ends.enumerated()), id: \.offset) { index, end in
                    Text("\(index + 1)").font(CardFont.text(11, .semiBold)).foregroundStyle(tickColour)
                        .position(x: proxy.size.width * end / total, y: proxy.size.height - 6)
                }
            }
        }
    }
}

/// One heartbeat per km (or mile): the spike's height and colour are that stretch's average heart rate.
private struct BeatStrip: View {
    struct Beat { var label: String; var bpm: Double? }
    let values: [Beat]
    let unit: String
    let colour: (Double) -> Color
    let tickColour: Color

    /// At most 12 beats: longer runs group neighbouring splits.
    static func beats(from splits: [Split]) -> [Beat] {
        let group = max(1, Int((Double(splits.count) / 12).rounded(.up)))
        return stride(from: 0, to: splits.count, by: group).map { start in
            let chunk = Array(splits[start..<min(start + group, splits.count)])
            let rates = chunk.compactMap(\.averageHeartRate)
            let label = chunk.count == 1 ? "\(start + 1)" : "\(start + 1)–\(start + chunk.count)"
            return Beat(label: label, bpm: rates.isEmpty ? nil : rates.reduce(0, +) / Double(rates.count))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let known = values.compactMap(\.bpm)
            let low = (known.min() ?? 120) - 12, high = (known.max() ?? 180)
            let base = proxy.size.height * 0.62
            let maxSpike = proxy.size.height * 0.42
            let width = proxy.size.width / CGFloat(max(values.count, 1))
            let spike = { (bpm: Double?) -> CGFloat in
                guard let bpm else { return 0 }
                return maxSpike * CGFloat(0.25 + 0.75 * (bpm - low) / max(high - low, 1))
            }
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: base))
                    for (index, beat) in values.enumerated() {
                        let x = CGFloat(index) * width, h = spike(beat.bpm)
                        path.addLine(to: CGPoint(x: x + width * 0.3, y: base))
                        path.addLine(to: CGPoint(x: x + width * 0.4, y: base + h * 0.25))
                        path.addLine(to: CGPoint(x: x + width * 0.5, y: base - h))
                        path.addLine(to: CGPoint(x: x + width * 0.6, y: base + h * 0.45))
                        path.addLine(to: CGPoint(x: x + width * 0.7, y: base))
                        path.addLine(to: CGPoint(x: x + width, y: base))
                    }
                }
                .stroke(CardColor.hot, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                .shadow(color: CardColor.hot.opacity(0.8), radius: 6)
                ForEach(Array(values.enumerated()), id: \.offset) { index, beat in
                    let x = (CGFloat(index) + 0.5) * width
                    if let bpm = beat.bpm {
                        Text("\(Int(bpm.rounded()))").font(CardFont.condensed(values.count > 8 ? 13 : 17))
                            .foregroundStyle(colour(bpm)).fixedSize()
                            .position(x: x, y: base - spike(bpm) - 12)
                    }
                    Text(values.count > 8 ? beat.label : "\(unit) \(beat.label)").font(CardFont.text(values.count > 8 ? 9 : 10, .semiBold))
                        .foregroundStyle(tickColour).fixedSize()
                        .position(x: x, y: proxy.size.height - 8)
                }
            }
        }
    }
}

/// An elevation profile as a line.
private struct ElevationLine: Shape {
    let values: [Double]
    func path(in rect: CGRect) -> Path {
        guard values.count > 1, let low = values.min(), let high = values.max() else { return Path() }
        let span = max(high - low, 1)
        var path = Path()
        for (index, value) in values.enumerated() {
            let point = CGPoint(x: rect.width * CGFloat(index) / CGFloat(values.count - 1), y: rect.maxY - rect.height * CGFloat((value - low) / span))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
