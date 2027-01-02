import SwiftUI
import TrainingEngine

/// The run's totals: distance, pace, time and heart rate, then max HR, effort, load, cadence
/// and time on target. With the map on the run screen; without it on share images (maps can't
/// be drawn into a picture).
struct RunTotalsCard: View {
    let log: RunLogModel
    let units: UnitSystem
    var showsMap = true

    var body: some View {
        let route = log.route
        var secondary: [RunStatsGrid.Stat] = [
            .init(label: "Max HR", value: log.maxHeartRate.map { "\(Int($0))" } ?? "--", unit: "bpm"),
            .init(label: "Effort", value: "\(Int(log.effort))", unit: "/10"),
            .init(label: "Load", value: "\(Int(log.load.rounded()))"),
        ]
        secondary += CadenceCard.stats(samples: log.stepSamples, distanceMeters: log.distanceMeters,
                                       durationSeconds: log.durationSeconds, units: units)
        if log.targetedSeconds > 0 {
            secondary.append(.init(label: "On target", value: "\(Int((log.timeInTargetSeconds / log.targetedSeconds * 100).rounded()))", unit: "%"))
        }
        return RunHeroCard(
            showsMap: showsMap && route.count > 1,
            stats: [
                .init(label: "Distance", value: Units.formatDistance(meters: log.distanceMeters, units: units), unit: Units.distanceUnitLabel(units)),
                .init(label: "Avg pace", value: log.averagePace.map { Units.formatPace($0, units: units) } ?? "--:--", unit: Units.paceUnitLabel(units)),
                .init(label: "Time", value: Units.formatMinutesSeconds(log.durationSeconds)),
                .init(label: "Avg HR", value: log.averageHeartRate.map { "\(Int($0))" } ?? "--"),
            ],
            secondary: secondary
        ) {
            RouteMap(route: route)
        }
    }
}

/// Each kilometre or mile: a bar (faster is longer), the time and the average heart rate.
struct RunSplitsCard: View {
    let log: RunLogModel
    let units: UnitSystem
    /// Moving time (stops left out, as Strava does) or total time since the start.
    @AppStorage("splits.movingTime") private var movingTime = true

    private struct Row { var label: String; var seconds: Double; var heartRate: Double?; var isPart: Bool }

    private var unitMeters: Double { units == .metric ? 1000 : Units.metersPerMile }

    private var movingResult: MovingSplits? {
        RunAnalysis.movingSplits(route: log.route, unitMeters: unitMeters, totalMeters: log.distanceMeters)
    }

    var body: some View {
        // Runs saved before splits filled their heart rate from the samples get it here too.
        let splits = Split.fillingHeartRates(log.splits, samples: log.heartRateSamples)
        let moving = movingResult.flatMap { $0.splits.count == splits.count ? $0 : nil }
        let useMoving = movingTime && moving != nil
        let rows = useMoving ? movingRows(moving!, splits: splits) : totalRows(splits)
        let full = rows.filter { !$0.isPart }.map(\.seconds)
        let fastest = full.min() ?? 0
        let slowest = full.max() ?? 1
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            KXSectionHeader("Splits", subtitle: (units == .metric ? "Per kilometre" : "Per mile")
                            + (useMoving ? " · moving time" : " · total time"))
            if moving != nil {
                Picker("Time", selection: $movingTime) {
                    Text("Moving").tag(true)
                    Text("Total").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("splits.timeMode")
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: KXSpacing.md) {
                    Text(row.label).font(KXFont.captionEmphasis).foregroundStyle(KXColor.inkSecondary)
                        .frame(width: 24, alignment: .leading)
                    GeometryReader { geo in
                        // Faster splits draw longer bars.
                        let range = max(slowest - fastest, 1)
                        let fraction = min(max(0.35 + 0.65 * (slowest - row.seconds) / range, 0.2), 1)
                        Capsule().fill(KXColor.run.opacity(row.isPart ? 0.6 : 1))
                            .frame(width: geo.size.width * fraction, height: 10)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(height: 20)
                    .accessibilityHidden(true)
                    Text(Units.formatMinutesSeconds(row.seconds))
                        .font(KXFont.bodyEmphasis.monospacedDigit()).frame(width: 56, alignment: .trailing)
                    Text(row.heartRate.map { "\(Int($0))" } ?? "")
                        .font(KXFont.caption.monospacedDigit()).foregroundStyle(KXColor.inkSecondary).frame(width: 32, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel((row.isPart ? "Last \(row.label) \(units == .metric ? "kilometres" : "miles"), pace " : "Split \(row.label), ")
                                    + Units.formatMinutesSeconds(row.seconds)
                                    + (row.heartRate.map { ", \(Int($0)) beats per minute" } ?? ""))
            }
            if useMoving, let moving, moving.stoppedSeconds >= 5 {
                Text("Stopped for \(Units.formatMinutesSeconds(moving.stoppedSeconds)), left out of these times. Total shows the clock.")
                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
        }
        .kxCard()
    }

    private func totalRows(_ splits: [Split]) -> [Row] {
        var rows = splits.map { Row(label: "\($0.index)", seconds: $0.durationSeconds, heartRate: $0.averageHeartRate, isPart: false) }
        let fraction = log.distanceMeters / unitMeters - Double(splits.count)
        let start = splits.map(\.durationSeconds).reduce(0, +)
        let seconds = log.durationSeconds - start
        if let row = partRow(fraction: fraction, seconds: seconds, from: start) { rows.append(row) }
        return rows
    }

    private func movingRows(_ moving: MovingSplits, splits: [Split]) -> [Row] {
        var rows = moving.splits.enumerated().map { index, seconds in
            Row(label: "\(index + 1)", seconds: seconds, heartRate: splits.indices.contains(index) ? splits[index].averageHeartRate : nil, isPart: false)
        }
        let start = splits.map(\.durationSeconds).reduce(0, +)
        if let row = partRow(fraction: moving.finalFraction, seconds: moving.finalSeconds, from: start) { rows.append(row) }
        return rows
    }

    /// The last part-km (e.g. 0.8 km), shown as a pace like the full splits.
    private func partRow(fraction: Double, seconds: Double, from start: Double) -> Row? {
        // Skip a sliver (under 0.1) or a run whose splits don't add up.
        guard fraction >= 0.1, fraction < 1, seconds > 0 else { return nil }
        let pace = seconds / fraction
        guard pace > 120, pace < 1800 else { return nil }
        let rates = log.heartRateSamples.filter { $0.elapsed >= start }.map(\.bpm)
        return Row(label: String(format: "%.1f", fraction), seconds: pace,
                   heartRate: rates.isEmpty ? nil : rates.reduce(0, +) / Double(rates.count), isPart: true)
    }
}

/// One of the run screen's cards, for sharing on its own.
enum RunStatCard: String, CaseIterable, Identifiable {
    case summary, pace, heartRate, elevation, paceElevation, zones, cadence, splits, laps, plannedVsActual
    var id: String { rawValue }

    var title: String {
        switch self {
        case .summary: return "Summary"
        case .pace: return "Pace"
        case .heartRate: return "Heart rate"
        case .elevation: return "Elevation"
        case .paceElevation: return "Pace & hills"
        case .zones: return "Zones"
        case .cadence: return "Cadence"
        case .splits: return "Splits"
        case .laps: return "Laps"
        case .plannedVsActual: return "Planned vs actual"
        }
    }

    /// The cards this run has data for, in the run screen's order (splits first when there are any,
    /// as the one most people share).
    static func available(for log: RunLogModel) -> [RunStatCard] {
        let route = log.isImportedFromStrava ? [] : log.route
        var cards: [RunStatCard] = []
        if !log.splits.isEmpty { cards.append(.splits) }
        cards.append(.summary)
        if RunAnalysis.paceSeries(route: route).count >= 3 { cards.append(.pace) }
        if RunAnalysis.heartRateSeries(log.heartRateSamples).count >= 3 { cards.append(.heartRate) }
        let elevation = RunAnalysis.elevationSeries(route: route).count >= 3
        if elevation { cards.append(.elevation) }
        if elevation && RunAnalysis.paceSeries(route: route).count >= 3 { cards.append(.paceElevation) }
        if log.heartRateSamples.count >= 3 { cards.append(.zones) }
        if !(log.stepSamples ?? []).isEmpty { cards.append(.cadence) }
        if !log.laps.isEmpty { cards.append(.laps) }
        if !log.segmentResults.isEmpty { cards.append(.plannedVsActual) }
        return cards
    }

    /// The same view the run screen shows.
    @ViewBuilder
    func view(log: RunLogModel, units: UnitSystem) -> some View {
        let route = log.isImportedFromStrava ? [] : log.route
        let format = DisplayFormat(units: units)
        switch self {
        case .summary:
            RunTotalsCard(log: log, units: units, showsMap: false)
        case .pace:
            RunLineChart(title: "Pace", points: RunAnalysis.paceSeries(route: route), kind: .pace(units))
        case .heartRate:
            RunLineChart(title: "Heart rate", points: RunAnalysis.heartRateSeries(log.heartRateSamples), kind: .heartRate)
        case .elevation:
            RunLineChart(title: "Elevation", points: RunAnalysis.elevationSeries(route: route), kind: .elevation(units),
                         subtitle: RunAnalysis.elevationGain(route: route).map { "\(format.elevation($0)) climbed" })
        case .paceElevation:
            PaceElevationChart(pace: RunAnalysis.paceSeries(route: route), elevation: RunAnalysis.elevationSeries(route: route), units: units)
        case .zones:
            HeartRateZonesCard(samples: log.heartRateSamples)
        case .cadence:
            CadenceCard(samples: log.stepSamples, splits: log.splits, units: units)
        case .splits:
            RunSplitsCard(log: log, units: units)
        case .laps:
            LapsCard(laps: log.laps, format: format)
        case .plannedVsActual:
            PlannedVsActualCard(results: log.segmentResults, format: format)
        }
    }
}
