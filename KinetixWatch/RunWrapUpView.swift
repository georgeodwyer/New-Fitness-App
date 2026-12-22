import SwiftUI
import TrainingEngine

/// The route's outline (unit-square points), drawn to fit its frame.
struct RouteOutlineShape: Shape {
    let points: [RouteOutlinePoints.Point]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        let side = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2)
        func place(_ p: RouteOutlinePoints.Point) -> CGPoint { CGPoint(x: origin.x + p.x * side, y: origin.y + p.y * side) }
        path.move(to: place(first))
        for point in points.dropFirst() { path.addLine(to: place(point)) }
        return path
    }
}

/// Top of the run summary: title, "Run complete", distance with the route beside it, and
/// time, average pace, heart rate and time on target.
struct WrapUpTotals: View {
    let wrapUp: RunWrapUp

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WatchOverline(wrapUp.title, color: WatchColor.run)
            Label("Run complete", systemImage: "checkmark")
                .font(WatchFont.overline).foregroundStyle(WatchColor.good).textCase(.uppercase)
            HStack(alignment: .center) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "%.2f", Units.distance(meters: wrapUp.distanceMeters, in: wrapUp.units)))
                        .font(WatchFont.number(52)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(Units.distanceUnitLabel(wrapUp.units).uppercased()).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
                }
                Spacer(minLength: 4)
                if wrapUp.outline.count > 1 {
                    RouteOutlineShape(points: wrapUp.outline)
                        .stroke(WatchColor.run, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 46, height: 46)
                        .accessibilityLabel("Route outline")
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                WrapUpStat(label: "Time", value: Units.formatMinutesSeconds(wrapUp.durationSeconds))
                WrapUpStat(label: "Avg pace", value: wrapUp.averagePace.map { Units.formatPace($0, units: wrapUp.units) } ?? "–:––")
                WrapUpStat(label: "Avg HR", value: wrapUp.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "–", color: WatchColor.warning)
                WrapUpStat(label: "On target", value: wrapUp.timeInTargetFraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                           color: WatchColor.good)
            }
        }
    }
}

/// Each part of the run: its target and what you ran, with a tick, "fast" or "slow".
struct WrapUpParts: View {
    let wrapUp: RunWrapUp

    /// Worth showing: more than one part, or a part with a target.
    static func shows(_ wrapUp: RunWrapUp) -> Bool {
        wrapUp.parts.count > 1 || wrapUp.parts.contains { $0.target != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WatchOverline("Parts").padding(.top, 6)
            ForEach(Array(wrapUp.parts.enumerated()), id: \.offset) { _, part in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(part.title).font(.caption2).foregroundStyle(WatchColor.inkSecondary)
                        Text(paces(part)).font(WatchFont.number(18)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 4)
                    mark(part)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                Divider()
            }
        }
    }

    /// "6:15 → 6:12" against a target, else just the pace.
    private func paces(_ part: RunWrapUp.Part) -> String {
        let ran = part.pace.map { Units.formatPace($0, units: wrapUp.units) } ?? "–:––"
        guard let target = part.target else { return ran }
        let middle = Pace(secondsPerKm: (target.fastest.secondsPerKm + target.slowest.secondsPerKm) / 2)
        return "\(Units.formatPace(middle, units: wrapUp.units)) → \(ran)"
    }

    @ViewBuilder private func mark(_ part: RunWrapUp.Part) -> some View {
        switch part.position {
        case .onTarget?:
            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(WatchColor.good)
                .accessibilityLabel("On target")
        case .tooFast?:
            Text("FAST").font(WatchFont.overline).foregroundStyle(WatchColor.warning)
        case .tooSlow?:
            Text("SLOW").font(WatchFont.overline).foregroundStyle(WatchColor.warning)
        case nil:
            EmptyView()
        }
    }
}

struct WrapUpStat: View {
    let label: String
    let value: String
    var color: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WatchOverline(label)
            Text(value).font(WatchFont.number(22)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WatchColor.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// A run recorded on the iPhone has finished: its summary, then Done.
struct PhoneRunWrapUpView: View {
    let wrapUp: RunWrapUp
    let onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                WrapUpTotals(wrapUp: wrapUp)
                if WrapUpParts.shows(wrapUp) { WrapUpParts(wrapUp: wrapUp) }
                Button("Done", action: onDone)
                    .buttonStyle(WatchFilledButtonStyle())
                    .padding(.top, 6)
                Text("Saved on your iPhone. Say how hard it was there.")
                    .font(.caption2).foregroundStyle(WatchColor.inkSecondary)
            }
        }
    }
}
