import SwiftUI
import Charts
import TrainingEngine

// MARK: - Strain and recovery

/// Readiness on Today, as a watch face: recovery as a ring of ticks, today's exertion as the thin
/// inner arc (its target shaded), legs in the gap at the bottom, and the readings behind recovery
/// (sleep, HRV, resting heart rate) beside it. Tap for the full breakdown.
struct StrainCard: View {
    let report: StrainReport
    /// Last night's Health data isn't in yet, so there's no recovery score.
    var isWaitingForLastNight = false

    @ScaledMetric(relativeTo: .title) private var dialSize: CGFloat = 168
    @State private var showDetail = false
    @State private var health = HealthService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            HStack(alignment: .center, spacing: KXSpacing.md) {
                if !showsReadings { Spacer(minLength: 0) }
                WatchFaceDial(recovery: report.recovery, strain: report.today.strain, target: report.target,
                              legs: report.legs.status, isWaitingForLastNight: isWaitingForLastNight)
                    .frame(width: dialSize, height: dialSize)
                    .accessibilityIdentifier("dashboard.recoveryBreakdown")
                if showsReadings {
                    readingRows
                        .frame(maxWidth: .infinity)
                } else {
                    Spacer(minLength: 0)
                }
            }
            if isWaitingForLastNight {
                VStack(spacing: KXSpacing.xs) {
                    Button {
                        health.stopWaitingForSleep()
                    } label: {
                        Label("Don't wait: use my check-in", systemImage: "hand.raised")
                    }
                    .buttonStyle(.kx(.outlined, fullWidth: true))
                    .accessibilityIdentifier("dashboard.stopWaiting")
                    Text("No sleep data yet (watch charging overnight?). Get a score now from your check-in and anything Health has; sleep is added if it arrives later.")
                        .font(KXFont.caption)
                        .foregroundStyle(KXColor.inkSecondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .kxCard()
        .contentShape(Rectangle())
        .onTapGesture { showDetail = true }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show what's behind your recovery and exertion") { showDetail = true }
        .accessibilityIdentifier("dashboard.exertion")
        .sheet(isPresented: $showDetail) {
            TodayBodyDetailView(report: report, isWaitingForLastNight: isWaitingForLastNight)
                .presentationDetents([.large])
        }
    }

    /// The readings beside the dial. Once we've stopped waiting for last night, readings Health
    /// hasn't sent are left out rather than shown as dashes.
    private var shownReadings: [RecoveryReading] {
        RecoveryReading.shown(RecoveryReading.live(health: health, recovery: report.recovery, waiting: isWaitingForLastNight),
                              waiting: isWaitingForLastNight)
    }

    /// With Health connected but none of its readings in (after "Don't wait"), the dial sits alone
    /// in the middle of the card. Without Health, the prompt to check in or connect stays.
    private var showsReadings: Bool {
        !(health.isConnected && shownReadings.isEmpty)
    }

    /// Sleep, HRV and resting heart rate as slim rows, each with an arrow against your usual.
    /// Without Apple Health: the parts of your check-in.
    @ViewBuilder private var readingRows: some View {
        let readings = shownReadings
        if readings.isEmpty {
            Text("Check in each morning, or connect Apple Health, for your recovery score.")
                .font(KXFont.caption)
                .foregroundStyle(KXColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: KXSpacing.xs) {
                ForEach(readings.sorted { $0.order < $1.order }) { reading in
                    ReadingRow(reading: reading)
                }
            }
        }
    }
}

/// One slim row beside the dial: "SLEEP   7:20   ↑".
private struct ReadingRow: View {
    let reading: RecoveryReading

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row
            if let calibration = reading.calibration {
                Label(calibration, systemImage: "gauge.with.dots.needle.33percent")
                    .font(KXFont.caption2)
                    .foregroundStyle(KXColor.inkTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.leading, KXSpacing.md)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.label) \(reading.value) \(reading.unit). \(reading.calibration ?? reading.note)")
    }

    private var row: some View {
        HStack(spacing: KXSpacing.sm) {
            Text(reading.shortLabel.uppercased())
                .font(KXFont.caption2)
                .tracking(1)
                .foregroundStyle(KXColor.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 52, alignment: .leading)
            Text(reading.value)
                .font(KXFont.number(20, relativeTo: .title3))
                .foregroundStyle(reading.value == "–" ? KXColor.inkTertiary : KXColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(reading.trend.symbol)
                .font(KXFont.captionEmphasis)
                .foregroundStyle(reading.trend.color)
        }
        .padding(.horizontal, KXSpacing.md)
        .padding(.vertical, 6)
        .overlay(Capsule().stroke(KXColor.border, lineWidth: 1))
    }
}

/// Recovery as a ring of watch-bezel ticks (red to amber to green, up to the score), today's
/// exertion as a thin inner arc with today's target shaded, the numbers in the middle and legs in
/// the gap at the bottom.
struct WatchFaceDial: View {
    let recovery: RecoveryScore?
    let strain: Double
    let target: StrainTarget
    let legs: LegsLoad.Status
    var isWaitingForLastNight = false

    private static let sweep = 0.75
    private static let startAngle = 135.0
    private static let ticks = 60.0

    private func share(_ value: Double) -> Double { min(max(value / Strain.maximum, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let tickWidth = size * 0.07
            let outer = size / 2 - tickWidth / 2 - 2
            let inner = outer * 0.775
            let period = 2 * .pi * outer / Self.ticks
            let tickStyle = StrokeStyle(lineWidth: tickWidth, dash: [period * 0.29, period * 0.71])
            let recoveryShare = min(max((recovery?.score ?? 0) / 100, 0), 1)
            let gradient = AngularGradient(colors: [KXColor.danger, KXColor.warning, KXColor.success],
                                           center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * Self.sweep))
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Group {
                    Circle().trim(from: 0, to: Self.sweep)
                        .stroke(KXColor.border, style: tickStyle)
                        .frame(width: outer * 2, height: outer * 2)
                    if recovery != nil {
                        Circle().trim(from: 0, to: Self.sweep * recoveryShare)
                            .stroke(gradient, style: tickStyle)
                            .frame(width: outer * 2, height: outer * 2)
                    }
                    Circle().trim(from: 0, to: Self.sweep)
                        .stroke(KXColor.surfaceTint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: inner * 2, height: inner * 2)
                    Circle().trim(from: Self.sweep * share(target.low), to: Self.sweep * share(target.high))
                        .stroke(KXColor.run.opacity(0.28), style: StrokeStyle(lineWidth: 9))
                        .frame(width: inner * 2, height: inner * 2)
                    Circle().trim(from: 0, to: Self.sweep * share(strain))
                        .stroke(strain > target.high ? KXColor.warning : KXColor.run, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: inner * 2, height: inner * 2)
                }
                .rotationEffect(.degrees(Self.startAngle))
                .position(center)
                if strain > 0 {
                    let angle = (Self.startAngle + 360 * Self.sweep * share(strain)) * .pi / 180
                    Circle()
                        .fill(strain > target.high ? KXColor.warning : KXColor.run)
                        .frame(width: 9, height: 9)
                        .position(x: center.x + inner * cos(angle), y: center.y + inner * sin(angle))
                }
                VStack(spacing: 0) {
                    Text("RECOVERY")
                        .font(KXFont.caption2)
                        .tracking(1.5)
                        .foregroundStyle(KXColor.inkSecondary)
                    Text(recovery.map { "\(Int($0.score))" } ?? "–")
                        .font(KXFont.number(size * 0.26, relativeTo: .largeTitle))
                        .foregroundStyle(recovery == nil ? KXColor.inkTertiary : KXColor.ink)
                    Text("EXERTION \(TodayFormat.one(strain))")
                        .font(KXFont.custom(.condensedSemiBold, 12, relativeTo: .caption))
                        .tracking(1)
                        .foregroundStyle(strain > target.high ? KXColor.warning : KXColor.run)
                }
                .position(center)
                Text(recovery == nil && isWaitingForLastNight ? "WAITING FOR SLEEP" : "LEGS \(legs.title.uppercased())")
                    .font(KXFont.custom(.condensedBold, 10, relativeTo: .caption2))
                    .tracking(1.5)
                    .foregroundStyle(legsColor)
                    .position(x: center.x, y: center.y + outer * 0.86)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var legsColor: Color {
        if recovery == nil && isWaitingForLastNight { return KXColor.inkSecondary }
        switch legs {
        case .fresh: return KXColor.success
        case .ok: return KXColor.inkSecondary
        case .tired: return KXColor.warning
        }
    }

    private var accessibilityText: String {
        let recoveryText = recovery.map { "Recovery \(Int($0.score)), \(TodayFormat.headline($0.band))" }
            ?? (isWaitingForLastNight ? "Recovery: waiting for last night's sleep" : "Recovery not yet available")
        return "\(recoveryText). Exertion today \(TodayFormat.one(strain)), target \(TodayFormat.one(target.low)) to \(TodayFormat.one(target.high)), "
            + "\(TodayFormat.status(strain: strain, target: target).lowercased()). Legs \(legs.title.lowercased())."
    }
}

/// A 270° dial for today's recovery: red to amber to green, a marker at the score and the
/// score itself in plain text.
struct RecoveryDial: View {
    let recovery: RecoveryScore?
    var isWaitingForLastNight = false

    private static let sweep = 0.75
    private static let startAngle = 135.0

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height / 0.86)
            let line = size * 0.075
            let radius = (size - line) / 2 - 4
            let center = CGPoint(x: geo.size.width / 2, y: size / 2)
            let share = min(max((recovery?.score ?? 0) / 100, 0), 1)
            let gradient = AngularGradient(colors: [KXColor.danger, KXColor.warning, KXColor.success],
                                           center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * Self.sweep))
            ZStack {
                Circle()
                    .trim(from: 0, to: Self.sweep)
                    .stroke(KXColor.border, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(Self.startAngle))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
                if recovery != nil {
                    // A soft glow under the coloured part.
                    Circle()
                        .trim(from: 0, to: Self.sweep * share)
                        .stroke(gradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(Self.startAngle))
                        .frame(width: radius * 2, height: radius * 2)
                        .position(center)
                        .blur(radius: line * 0.6)
                        .opacity(0.5)
                    Circle()
                        .trim(from: 0, to: Self.sweep * share)
                        .stroke(gradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(Self.startAngle))
                        .frame(width: radius * 2, height: radius * 2)
                        .position(center)
                    let angle = (Self.startAngle + 360 * Self.sweep * share) * .pi / 180
                    Circle()
                        .fill(KXColor.surface)
                        .overlay(Circle().stroke(KXColor.ink, lineWidth: line * 0.3))
                        .frame(width: line * 1.15, height: line * 1.15)
                        .position(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                }
                VStack(spacing: 2) {
                    KXOverline("Recovery")
                    if let recovery {
                        Text("\(Int(recovery.score))")
                            .font(KXFont.number(size * 0.3, relativeTo: .largeTitle))
                            .foregroundStyle(KXColor.ink)
                        Text(TodayFormat.headline(recovery.band))
                            .font(KXFont.captionEmphasis)
                            .foregroundStyle(TodayFormat.color(recovery.band))
                    } else {
                        Text("–")
                            .font(KXFont.number(size * 0.3, relativeTo: .largeTitle))
                            .foregroundStyle(KXColor.inkTertiary)
                        Text(isWaitingForLastNight ? "Waiting for last night's sleep" : "Not yet")
                            .font(KXFont.caption)
                            .foregroundStyle(KXColor.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(width: radius * 1.5)
                .position(center)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recovery.map { "Recovery \(Int($0.score)), \(TodayFormat.headline($0.band))" }
                            ?? (isWaitingForLastNight ? "Recovery: waiting for last night's sleep" : "Recovery not yet available"))
    }
}

/// Today's exertion (0–100) on a bar, with today's target range drawn as a dashed box.
struct ExertionBar: View {
    let strain: Double
    let target: StrainTarget
    @Environment(\.colorScheme) private var scheme

    private func share(_ value: Double) -> CGFloat { CGFloat(min(max(value / Strain.maximum, 0), 1)) }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(KXColor.surfaceTint)
                Capsule()
                    .fill(strain > target.high
                          ? AnyShapeStyle(KXColor.warning)
                          : scheme == .dark ? AnyShapeStyle(LinearGradient(colors: [KXColor.run, KXColor.accent], startPoint: .leading, endPoint: .trailing))
                                            : AnyShapeStyle(KXColor.accent))
                    .frame(width: max(height, width * share(strain)))
                    .opacity(strain > 0 ? 1 : 0)
                Capsule()
                    .strokeBorder(KXColor.inkSecondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: max(height, width * (share(target.high) - share(target.low))), height: height + 8)
                    .offset(x: width * share(target.low))
            }
        }
    }
}

/// One reading behind recovery for the row under the dial: "61 ms · ▲ 4% vs usual".
struct RecoveryReading: Identifiable {
    let label: String
    let value: String
    let unit: String
    let note: String
    let noteColor: Color
    /// "Calibrating · 3 of 7 nights" while there aren't enough days yet to know your usual.
    var calibration: String? = nil
    var id: String { label }

    /// For the slim rows beside the dial.
    var shortLabel: String {
        switch label {
        case "Resting HR", "Sleeping HR": return "Rest HR"
        default: return label
        }
    }

    /// Sleep first, then HRV, then resting heart rate, then anything else.
    var order: Int {
        switch label {
        case "Sleep": return 0
        case "HRV": return 1
        case "Resting HR", "Sleeping HR": return 2
        default: return 3
        }
    }

    /// ↑ / ↓ / – against your usual, coloured by whether that's good.
    var trend: (symbol: String, color: Color) {
        if note.hasPrefix("▲") { return ("↑", noteColor) }
        if note.hasPrefix("▼") { return ("↓", noteColor) }
        if let percent = Int(note.prefix { $0.isNumber }), note.contains("% of usual") {
            if percent >= 103 { return ("↑", KXColor.success) }
            if percent <= 90 { return ("↓", KXColor.warning) }
        }
        return value == "–" ? ("", KXColor.inkTertiary) : ("–", KXColor.inkSecondary)
    }

    var view: some View {
        VStack(alignment: .leading, spacing: 1) {
            KXOverline(label)
            (Text(value).font(KXFont.number(24, relativeTo: .title3)).foregroundColor(KXColor.ink)
                + Text(unit.isEmpty ? "" : " " + unit).font(KXFont.caption).foregroundColor(KXColor.inkSecondary))
            Text(note)
                .font(KXFont.captionEmphasis)
                .foregroundStyle(noteColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    /// Which readings to show beside the dial: all of them while waiting for last night (each says
    /// "waiting"), otherwise only the ones with a value.
    static func shown(_ readings: [RecoveryReading], waiting: Bool) -> [RecoveryReading] {
        waiting ? readings : readings.filter { $0.value != "–" }
    }

    /// HRV, resting heart rate and last night's sleep, straight from Health, so they show even
    /// before there's a score. Without Health, the parts of the recovery score (check-in).
    @MainActor
    static func live(health: HealthService, recovery: RecoveryScore?, waiting: Bool) -> [RecoveryReading] {
        guard health.isConnected else { return recovery.map(readings) ?? [] }
        let missing = waiting ? "waiting" : "no reading"
        var result: [RecoveryReading] = []
        if let hrv = health.hrv {
            let percent = hrv.baseline > 0 ? Int(((hrv.today / hrv.baseline - 1) * 100).rounded()) : 0
            result.append(RecoveryReading(label: "HRV", value: "\(Int(hrv.today.rounded()))", unit: "ms",
                                          note: percent == 0 ? "Your usual" : "\(percent > 0 ? "▲" : "▼") \(abs(percent))% vs usual",
                                          noteColor: percent == 0 ? KXColor.inkSecondary : (percent > 0 ? KXColor.success : KXColor.warning)))
        } else if let ms = health.hrvLastNight, health.hrvNightsSoFar < BalanceRules.current.recovery.hrvMinimumReadings {
            // Last night's reading is in, but there aren't enough nights yet to know your usual.
            let note = Calibration.note(have: health.hrvNightsSoFar, need: BalanceRules.current.recovery.hrvMinimumReadings, unit: "nights")
            result.append(RecoveryReading(label: "HRV", value: "\(Int(ms.rounded()))", unit: "ms",
                                          note: note, noteColor: KXColor.inkSecondary, calibration: note))
        } else {
            result.append(RecoveryReading(label: "HRV", value: "–", unit: "", note: missing, noteColor: KXColor.inkSecondary))
        }
        if let rhr = health.restingHeartRate {
            let delta = Int(rhr.difference.rounded())
            result.append(RecoveryReading(label: rhr.isFromSleep ? "Sleeping HR" : "Resting HR", value: "\(Int(rhr.today.rounded()))", unit: "bpm",
                                          note: delta == 0 ? "Your usual" : "\(delta < 0 ? "▼" : "▲") \(abs(delta)) bpm",
                                          noteColor: delta == 0 ? KXColor.inkSecondary : (delta < 0 ? KXColor.success : KXColor.warning)))
        } else if let bpm = health.restingHeartRateToday, health.restingHeartRateDaysSoFar < RestingHeartRateSignal.minimumHistory {
            let note = Calibration.note(have: health.restingHeartRateDaysSoFar, need: RestingHeartRateSignal.minimumHistory, unit: "days")
            result.append(RecoveryReading(label: "Resting HR", value: "\(Int(bpm.rounded()))", unit: "bpm",
                                          note: note, noteColor: KXColor.inkSecondary, calibration: note))
        } else {
            result.append(RecoveryReading(label: "Resting HR", value: "–", unit: "", note: missing, noteColor: KXColor.inkSecondary))
        }
        if let hours = health.lastNightSleepHours {
            let minutes = Int((hours * 60).rounded())
            let calibration = health.usualSleepHours == nil ? Calibration.note(have: health.sleepNightsSoFar, need: 5, unit: "nights") : nil
            let note = health.usualSleepHours.map { "\(Int((hours / $0 * 100).rounded()))% of usual" } ?? "last night"
            result.append(RecoveryReading(label: "Sleep", value: String(format: "%d:%02d", minutes / 60, minutes % 60), unit: "",
                                          note: note, noteColor: KXColor.inkSecondary, calibration: calibration))
        } else {
            result.append(RecoveryReading(label: "Sleep", value: "–", unit: "",
                                          note: health.stoppedWaitingToday ? "not in yet" : missing, noteColor: KXColor.inkSecondary))
        }
        return result
    }

    /// Up to three readings (HRV, resting heart rate, sleep, then your score) from the
    /// recovery breakdown.
    static func readings(_ recovery: RecoveryScore) -> [RecoveryReading] {
        recovery.parts.compactMap(reading).prefix(3).map { $0 }
    }

    private static func firstInt(_ pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    private static func reading(_ part: RecoveryScore.Part) -> RecoveryReading? {
        let detail = part.detail
        switch part.name {
        case "HRV":
            guard let ms = firstInt("(\\d+) ms", in: detail) else { return nil }
            let percent = firstInt("(\\d+)% (?:above|below)", in: detail) ?? 0
            let up = detail.contains("% above")
            return RecoveryReading(label: "HRV", value: "\(ms)", unit: "ms",
                                   note: percent == 0 ? "Your usual" : "\(up ? "▲" : "▼") \(percent)% vs usual",
                                   noteColor: percent == 0 ? KXColor.inkSecondary : (up ? KXColor.success : KXColor.warning))
        case "Resting HR", "Sleeping HR":
            guard let bpm = firstInt("(\\d+) bpm", in: detail) else { return nil }
            let delta = firstInt("(\\d+) (?:above|below)", in: detail) ?? 0
            let below = detail.contains("below")
            return RecoveryReading(label: part.name, value: "\(bpm)", unit: "bpm",
                                   note: delta == 0 ? "Your usual" : "\(below ? "▼" : "▲") \(delta) bpm",
                                   noteColor: delta == 0 ? KXColor.inkSecondary : (below ? KXColor.success : KXColor.warning))
        case "Sleep":
            let asleep = detail.components(separatedBy: " asleep").first ?? detail
            let aim = detail.components(separatedBy: "aim ").dropFirst().first?.components(separatedBy: " (").first
            return RecoveryReading(label: "Sleep", value: asleep, unit: "",
                                   note: aim.map { "aim \($0)" } ?? "last night", noteColor: KXColor.inkSecondary)
        default:
            return RecoveryReading(label: part.name, value: "\(Int(part.score.rounded()))", unit: "",
                                   note: "check-in", noteColor: KXColor.inkSecondary)
        }
    }
}

/// Small shared formatting for the exertion card and its detail screen.
enum TodayFormat {
    /// Exertion as a whole number (0–100).
    static func one(_ value: Double) -> String { "\(Int(max(0, value).rounded()))" }

    static func status(strain: Double, target: StrainTarget) -> String {
        if strain > target.high { return "Above today's target" }
        if strain >= target.low { return "In today's target" }
        return "\(one(target.low - strain)) to go today"
    }

    /// "Good · ready to push" under the recovery score.
    static func headline(_ band: RecoveryScore.Band) -> String {
        switch band {
        case .low: return "Low · take it easier"
        case .fair: return "Fair · go steady"
        case .good: return "Good · ready to push"
        case .great: return "Great · ready to push"
        }
    }

    static func color(_ band: RecoveryScore.Band) -> Color {
        switch band {
        case .low: return KXColor.danger
        case .fair: return KXColor.warning
        case .good, .great: return KXColor.success
        }
    }

    static func legsLevel(_ status: LegsLoad.Status) -> KXStatusPill.Level {
        switch status {
        case .fresh: return .optimal
        case .ok: return .neutral
        case .tired: return .low
        }
    }
}

/// Everything behind today's numbers: the recovery breakdown, then exertion (why today's
/// target is what it is, what's counted so far, this week against your usual) and legs.
struct TodayBodyDetailView: View {
    let report: StrainReport
    var isWaitingForLastNight = false
    @Environment(\.dismiss) private var dismiss

    private var strain: Double { report.today.strain }
    private var target: StrainTarget { report.target }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KXSpacing.xl) {
                    VStack(alignment: .leading, spacing: KXSpacing.md) {
                        KXSectionHeader("Recovery") { InfoButton(.recovery) }
                        CalibrationSection(notes: HealthService.shared.calibrationNotes)
                        if let recovery = report.recovery {
                            RecoveryBreakdownSection(recovery: recovery)
                        } else {
                            Text(isWaitingForLastNight
                                 ? "Waiting for last night's sleep from Apple Health. Pull down on Today to refresh."
                                 : "Add your score, or connect Apple Health, to see your recovery.")
                                .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    exertion
                    VStack(alignment: .leading, spacing: KXSpacing.sm) {
                        KXSectionHeader("Legs", subtitle: report.legs.status.title)
                        Text(report.legs.status.advice)
                            .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if report.legs.usual == nil {
                            CalibrationLabel("Calibrating · compared with standard levels until there are 2 weeks of training, then with your usual.")
                        }
                    }
                    // Readiness in one place: the last days' exertion and body data from Apple Health.
                    DailyStrainChart(days: report.days, target: report.target, dayTargets: report.dayTargets)
                    BodyCard()
                }
                .padding(KXSpacing.screenMargin)
            }
            .background(KXColor.background.ignoresSafeArea())
            .navigationTitle("Readiness")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(KXColor.accent)
    }

    private var exertion: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            KXSectionHeader("Exertion", subtitle: "\(TodayFormat.one(strain)) of 100 · target \(TodayFormat.one(target.low))–\(TodayFormat.one(target.high))")
            Text(TodayFormat.status(strain: strain, target: target) + ". " + target.reason)
                .font(KXFont.callout)
                .foregroundStyle(KXColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !report.today.activities.isEmpty { activities }
            WeekVsUsualBar(ratio: report.weekVsUsual)
        }
        .kxCard()
    }

    private var activities: some View {
        VStack(alignment: .leading, spacing: KXSpacing.xs) {
            ForEach(report.today.activities) { activity in
                HStack {
                    Image(systemName: symbol(activity.source))
                        .foregroundStyle(KXColor.inkSecondary)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    Text(activity.name).font(KXFont.callout).foregroundStyle(KXColor.ink)
                    if activity.usedHeartRate {
                        Image(systemName: "heart.fill").font(KXFont.caption2).foregroundStyle(KXColor.danger)
                            .accessibilityLabel("from heart rate")
                    }
                    Spacer()
                    Text("+\(TodayFormat.one(Strain.strain(load: activity.load)))")
                        .font(KXFont.captionEmphasis.monospacedDigit())
                        .foregroundStyle(KXColor.inkSecondary)
                }
            }
            Text("Exertion isn't additive: each point takes more than the last, so the day's total is less than the sum.")
                .font(KXFont.caption2)
                .foregroundStyle(KXColor.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func symbol(_ source: StrainActivity.Source) -> String {
        switch source {
        case .run: return "figure.run"
        case .lift: return "dumbbell"
        case .other: return "figure.mixed.cardio"
        case .steps: return "figure.walk"
        }
    }
}

/// A 0–100 ring: today's strain over a faint target band.
struct StrainRing: View {
    let strain: Double
    let target: StrainTarget
    var lineWidth: CGFloat = 12

    private func share(_ value: Double) -> Double { min(max(value / Strain.maximum, 0), 1) }

    var body: some View {
        ZStack {
            Circle().stroke(KXColor.border, lineWidth: lineWidth)
            Circle()
                .trim(from: share(target.low), to: share(target.high))
                .stroke(KXColor.accent.opacity(0.25), style: StrokeStyle(lineWidth: lineWidth + 6, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0, to: share(strain))
                .stroke(strain > target.high ? KXColor.warning : KXColor.accent,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(TodayFormat.one(strain))
                    .font(KXFont.number(34))
                    .foregroundStyle(KXColor.ink)
                Text("of 100").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Exertion \(TodayFormat.one(strain)) of 100")
        .accessibilityValue("Target \(TodayFormat.one(target.low)) to \(TodayFormat.one(target.high))")
    }
}

/// "This week: 112% of your usual" on a 0–200% bar with the normal range marked.
struct WeekVsUsualBar: View {
    let ratio: Double?

    private var normal: ClosedRange<Double> { LoadStatus.optimalRange }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.xs) {
            HStack {
                Text("This week vs your usual").font(KXFont.captionEmphasis).foregroundStyle(KXColor.inkSecondary)
                Spacer()
                Text(ratio.map { "\(Int(($0 * 100).rounded()))%" } ?? "Calibrating")
                    .font(KXFont.captionEmphasis.monospacedDigit())
                    .foregroundStyle(KXColor.ink)
            }
            GeometryReader { geo in
                let width = geo.size.width
                let x = { (value: Double) in width * min(max(value, 0), 2) / 2 }
                ZStack(alignment: .leading) {
                    Capsule().fill(KXColor.border).frame(height: 8)
                    Rectangle().fill(KXColor.success.opacity(0.35))
                        .frame(width: x(normal.upperBound) - x(normal.lowerBound), height: 8)
                        .offset(x: x(normal.lowerBound))
                    if let ratio {
                        Capsule().fill(ratio > normal.upperBound ? KXColor.warning : KXColor.ink)
                            .frame(width: max(8, x(ratio)), height: 8)
                    }
                }
            }
            .frame(height: 8)
            Text(caption)
                .font(KXFont.caption2)
                .foregroundStyle(KXColor.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        guard let ratio else { return "Calibrating: your last 7 days against an average week of the last 4, once there's two weeks of training." }
        if ratio > normal.upperBound { return "A big jump on your usual week. Keep an eye on recovery: if it drops, starting a session offers a lighter version." }
        if ratio < normal.lowerBound { return "Lighter than usual: fine for a recovery week." }
        return "Green is a normal week (\(Int(normal.lowerBound * 100))–\(Int(normal.upperBound * 100))% of your usual)."
    }
}

/// "Calibrating" in the first days after signing up: a gauge and why there's no comparison yet.
struct CalibrationLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "gauge.with.dots.needle.33percent")
            .font(KXFont.caption)
            .foregroundStyle(KXColor.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What's still calibrating (HRV, resting heart rate, sleep), and that each joins the recovery
/// score once Kinetix knows your usual. Hidden once nothing is.
struct CalibrationSection: View {
    let notes: [CalibrationItem]

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                Text("Calibrating your usual").font(KXFont.headline).foregroundStyle(KXColor.ink)
                Text("Kinetix compares each reading with your own normal, so it needs a few days of data first. Until then, a reading still calibrating doesn't move your recovery score (sleep is scored against 7–9 hours).")
                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(notes) { item in
                    HStack {
                        Text(item.name).font(KXFont.captionEmphasis).foregroundStyle(KXColor.ink)
                        Spacer()
                        Text(item.note.replacingOccurrences(of: "Calibrating · ", with: ""))
                            .font(KXFont.caption.monospacedDigit()).foregroundStyle(KXColor.inkSecondary)
                    }
                }
            }
            .padding(KXSpacing.md)
            .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("readiness.calibrating")
        }
    }
}

/// What makes up today's recovery: each reading, its score, its share and the points it adds.
struct RecoveryBreakdownSection: View {
    let recovery: RecoveryScore

    private var sorted: [RecoveryScore.Part] { recovery.parts.sorted { $0.share > $1.share } }

    /// Check-in only (no watch readings) has its own rules.
    private var explanation: String {
        if recovery.parts.contains(where: { $0.name == "Energy" }) {
            return "From your check-in: sleep and energy 35% each, soreness 30% (legs 20%, upper body 10%). Sleep and energy: 3 shows as 72, a normal day. Not sore shows as 80, a normal good day rather than a bonus. A 2 on sleep or energy caps the score at 65 (both at 58), and the worst answer on anything caps it at 55, so a rough day always shows."
        }
        return "Each reading is compared with your usual and scored 0–100: a normal day for you is about 72, better than usual 85+, and 90+ means clearly better on that reading. The total is the readings weighted HRV 37.5%, resting heart rate 21%, sleep 17% and your check-in 25%; a missing reading is left out and the others share its weight. \"Your usual\" is the middle of your last 30 days."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.lg) {
            HStack(alignment: .firstTextBaseline, spacing: KXSpacing.sm) {
                Text("\(Int(recovery.score))").font(KXFont.display).foregroundStyle(KXColor.ink)
                Text(recovery.band.title).font(KXFont.headline).foregroundStyle(KXColor.inkSecondary)
            }
            contributionBar
            ForEach(sorted, id: \.name) { part in
                row(part)
            }
            Text(explanation)
                .font(KXFont.caption)
                .foregroundStyle(KXColor.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The total as segments, one per reading, sized by the points each adds.
    private var contributionBar: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(sorted, id: \.name) { part in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color(for: part.name))
                        .frame(width: max(0, geo.size.width * part.points / 100 - 2))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KXColor.border, in: RoundedRectangle(cornerRadius: 3))
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    private func row(_ part: RecoveryScore.Part) -> some View {
        HStack(alignment: .top, spacing: KXSpacing.md) {
            Circle().fill(color(for: part.name)).frame(width: 10, height: 10).padding(.top, 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(part.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                Text(part.detail).font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                Text(part.rule).font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int(part.score.rounded()))/100").font(KXFont.bodyEmphasis.monospacedDigit()).foregroundStyle(KXColor.ink)
                Text("+\(Int(part.points.rounded())) pts · \(Int((part.share * 100).rounded()))%")
                    .font(KXFont.caption.monospacedDigit()).foregroundStyle(KXColor.inkSecondary)
            }
        }
        .padding(KXSpacing.md)
        .background(KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func color(for name: String) -> Color {
        switch name {
        case "HRV": return KXColor.accent
        case "Resting HR", "Sleeping HR": return KXColor.lift
        case "Sleep": return KXColor.teal
        default: return KXColor.warning
        }
    }
}

// MARK: - Daily strain chart

/// Strain per day for the last week or month, each day against its own target (that day's
/// planned sessions plus everyday activity; today's also takes recovery into account).
struct DailyStrainChart: View {
    let days: [DayStrain]
    var target: StrainTarget?
    /// Each day's own target (start of day → target). Empty: today's target is shown for all days.
    var dayTargets: [Date: StrainTarget] = [:]

    private func target(for day: DayStrain) -> StrainTarget? {
        dayTargets.isEmpty ? target : dayTargets[Calendar.kinetix.startOfDay(for: day.date)]
    }
    @State private var selected: Date?
    @AppStorage("dashboard.loadRange") private var range = 7

    private var shown: [DayStrain] { Array(days.suffix(range)) }
    private var isWeek: Bool { range == 7 }

    private var selectedDay: DayStrain? {
        guard let selected else { return nil }
        return shown.first { Calendar.kinetix.isDate($0.date, inSameDayAs: selected) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    KXOverline("Daily exertion")
                    Text(isWeek ? "Last 7 days" : "Last 30 days").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                }
                Spacer()
                Picker("Period", selection: $range) {
                    Text("Week").tag(7)
                    Text("Month").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
                .accessibilityIdentifier("dashboard.loadRange")
            }
            Chart {
                if dayTargets.isEmpty, let target {
                    // Today's target as a shaded band behind the bars.
                    RectangleMark(yStart: .value("Low", target.low), yEnd: .value("High", target.high))
                        .foregroundStyle(KXColor.accent.opacity(0.1))
                    ForEach([target.low, target.high], id: \.self) { value in
                        RuleMark(y: .value("Target", value))
                            .foregroundStyle(KXColor.accent.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                } else {
                    // Each day's own target, as a band behind that day's bar.
                    ForEach(shown) { day in
                        if let dayTarget = target(for: day) {
                            RectangleMark(x: .value("Day", day.date, unit: .day),
                                          yStart: .value("Low", dayTarget.low), yEnd: .value("High", dayTarget.high),
                                          width: .ratio(isWeek ? 0.9 : 1))
                                .foregroundStyle(KXColor.accent.opacity(Calendar.kinetix.isDateInToday(day.date) ? 0.22 : 0.12))
                        }
                    }
                }
                ForEach(shown) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Exertion", day.strain), width: .fixed(isWeek ? 26 : 7))
                        .foregroundStyle(barColor(day))
                        .cornerRadius(isWeek ? 6 : 3)
                }
                if let day = selectedDay {
                    RuleMark(x: .value("Day", day.date, unit: .day))
                        .foregroundStyle(KXColor.inkTertiary)
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            tooltip(day)
                        }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(KXColor.border)
                    AxisValueLabel().foregroundStyle(KXColor.inkSecondary)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: isWeek ? 1 : 7)) { _ in
                    AxisValueLabel(format: isWeek ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated), centered: true)
                        .foregroundStyle(KXColor.inkSecondary)
                }
            }
            .chartXScale(range: .plotDimension(startPadding: 2, endPadding: isWeek ? 2 : 14))
            .chartXSelection(value: $selected)
            .frame(height: 190)
            .accessibilityLabel("Daily exertion, last \(range) days")
            Text(target == nil && dayTargets.isEmpty ? "Touch and drag across the chart to see each day."
                 : dayTargets.isEmpty ? "The shaded band is today's target; amber days went over it. Touch and drag to see each day."
                 : "The shaded bands are each day's target, from that day's plan; amber days went over theirs. Touch and drag to see each day.")
                .font(KXFont.caption2).foregroundStyle(KXColor.inkTertiary)
        }
        .kxCard()
    }

    /// Today in the accent colour, days over the target in amber, the rest in the run colour.
    private func barColor(_ day: DayStrain) -> Color {
        if Calendar.kinetix.isDateInToday(day.date) { return KXColor.accent }
        if let dayTarget = target(for: day), day.strain > dayTarget.high { return KXColor.warning }
        return KXColor.run
    }

    private func tooltip(_ day: DayStrain) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.date.formatted(.dateTime.weekday(.abbreviated).day().month())).font(KXFont.caption2Emphasis)
            Text("Exertion \(TodayFormat.one(day.strain))").font(KXFont.caption2Emphasis)
            if let dayTarget = target(for: day) {
                Text("Target \(Int(dayTarget.low.rounded()))–\(Int(dayTarget.high.rounded()))").font(KXFont.caption2)
                    .foregroundStyle(KXColor.inkSecondary)
            }
            ForEach(day.activities.prefix(4)) { activity in
                Text(activity.name).font(KXFont.caption2)
            }
        }
        .foregroundStyle(KXColor.ink)
        .padding(KXSpacing.sm)
        .background(KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.sm))
        .shadow(color: KXShadow.color, radius: 6, y: 2)
    }
}
