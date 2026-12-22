import SwiftUI
import Charts
import TrainingEngine

/// Pace laid over the elevation profile, so you can see where hills slowed you down.
/// Both are scaled to fit one chart: pace on the left axis (higher is faster), height on
/// the right.
struct PaceElevationChart: View {
    let pace: [RunChartPoint]
    let elevation: [RunChartPoint]
    let units: UnitSystem
    @State private var selectedMinute: Double?

    private var format: DisplayFormat { DisplayFormat(units: units) }
    private var paceScale: OverlayScale { OverlayScale(values: pace.map(\.value), flipped: true) }
    private var heightScale: OverlayScale { OverlayScale(values: elevation.map(\.value), minimumSpan: 20) }

    private func nearest(_ points: [RunChartPoint], to minute: Double) -> RunChartPoint? {
        points.min { abs($0.elapsed / 60 - minute) < abs($1.elapsed / 60 - minute) }
    }

    var body: some View {
        let paceScale = paceScale, heightScale = heightScale
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            HStack(alignment: .top) {
                KXSectionHeader("Pace and elevation", subtitle: "See where the hills slowed you down")
                Spacer()
                if let selectedMinute, let p = nearest(pace, to: selectedMinute), let h = nearest(elevation, to: selectedMinute) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(Units.formatPace(Pace(secondsPerKm: p.value), units: units) + Units.paceUnitLabel(units))
                            .font(KXFont.bodyEmphasis.monospacedDigit()).foregroundStyle(KXColor.run)
                        Text(format.elevation(h.value)).font(KXFont.caption.monospacedDigit()).foregroundStyle(KXColor.success)
                    }
                }
            }
            Chart {
                ForEach(elevation) { point in
                    AreaMark(x: .value("Minutes", point.elapsed / 60),
                             yStart: .value("Floor", 0), yEnd: .value("Height", heightScale.position(point.value)),
                             series: .value("Series", "Elevation"))
                        .foregroundStyle(KXColor.success.opacity(0.2))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Minutes", point.elapsed / 60), y: .value("Height", heightScale.position(point.value)),
                             series: .value("Series", "Elevation"))
                        .foregroundStyle(KXColor.success)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
                ForEach(pace) { point in
                    LineMark(x: .value("Minutes", point.elapsed / 60), y: .value("Pace", paceScale.position(point.value)),
                             series: .value("Series", "Pace"))
                        .foregroundStyle(KXColor.run)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                if let selectedMinute {
                    RuleMark(x: .value("Minutes", selectedMinute))
                        .foregroundStyle(KXColor.inkTertiary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartYScale(domain: -0.05...1.05)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine().foregroundStyle(KXColor.border)
                    AxisValueLabel { if let minute = value.as(Double.self) { Text("\(Int(minute)) min") } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 0.5, 1]) { value in
                    AxisGridLine().foregroundStyle(KXColor.border)
                    AxisValueLabel {
                        if let position = value.as(Double.self) {
                            Text(Units.formatPace(Pace(secondsPerKm: paceScale.value(at: position)), units: units))
                                .foregroundStyle(KXColor.run)
                        }
                    }
                }
                AxisMarks(position: .trailing, values: [0, 0.5, 1]) { value in
                    AxisValueLabel {
                        if let position = value.as(Double.self) {
                            Text(format.elevation(heightScale.value(at: position))).foregroundStyle(KXColor.success)
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedMinute)
            .frame(height: 200)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pace and elevation chart")
            HStack(spacing: KXSpacing.md) {
                legend("Pace", KXColor.run)
                legend("Elevation", KXColor.success)
            }
        }
        .kxCard()
        .accessibilityIdentifier("run.paceElevation")
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
        }
        .accessibilityHidden(true)
    }
}
