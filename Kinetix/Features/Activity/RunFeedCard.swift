import SwiftUI
import TrainingEngine

/// A run in the Activity feed, boxed like a gym session: the run, its distance, pace and time,
/// and an outline of the route (treadmill runs show a treadmill mark instead).
struct RunFeedCard: View {
    let run: RunLogModel
    let units: UnitSystem

    var body: some View {
        let format = DisplayFormat(units: units)
        let outline = RouteOutlineCache.points(for: run)
        HStack(spacing: KXSpacing.md) {
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                HStack(spacing: KXSpacing.xs) {
                    Text(run.title.isEmpty ? "Run" : run.title)
                        .font(KXFont.bodyEmphasis)
                        .foregroundStyle(KXColor.ink)
                        .lineLimit(1)
                    if let tag = run.sourceTag, tag != "Planned", tag != "Recorded" {
                        KXChip(text: tag, variant: .outlined).scaleEffect(0.85)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: KXSpacing.lg) {
                    stat(format.distance(run.distanceMeters, decimals: 2), "distance")
                    if let pace = run.averagePace { stat(Units.formatPace(pace, units: units), "pace" + Units.paceUnitLabel(units)) }
                    stat(Units.formatMinutesSeconds(run.durationSeconds), "time")
                }
            }
            Spacer(minLength: KXSpacing.xs)
            Group {
                if outline.count >= 2 {
                    RouteOutline(points: outline)
                        .stroke(KXColor.run, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .padding(8)
                } else {
                    Image(systemName: run.isTreadmill ? "figure.run.treadmill" : "figure.run")
                        .font(.title2)
                        .foregroundStyle(KXColor.run)
                }
            }
            .frame(width: 72, height: 72)
            .background(KXColor.run.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityHidden(true)
        }
        .kxCard(padding: KXSpacing.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(KXFont.number(18, relativeTo: .headline)).foregroundStyle(KXColor.ink).lineLimit(1)
            Text(label).font(KXFont.caption2).foregroundStyle(KXColor.inkSecondary)
        }
    }
}

/// The route's shape in a unit square (north up, true proportions), drawn to any frame.
struct RouteOutline: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        let side = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2)
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * side, y: origin.y + p.y * side) }
        path.move(to: place(first))
        for point in points.dropFirst() { path.addLine(to: place(point)) }
        return path
    }
}

/// Route outlines worked out once per run (reading a whole route is slow for a list).
@MainActor
enum RouteOutlineCache {
    private static var cache: [String: [CGPoint]] = [:]

    static func points(for run: RunLogModel) -> [CGPoint] {
        let key = "\(run.id.uuidString)-\(run.updatedAt.timeIntervalSince1970)"
        if let hit = cache[key] { return hit }
        let points = outline(run.route)
        if cache.count > 300 { cache.removeAll() }
        cache[key] = points
        return points
    }

    /// At most 80 points, scaled to a unit square keeping the route's shape (longitude
    /// shrunk by latitude), centred.
    static func outline(_ route: [RoutePoint]) -> [CGPoint] {
        guard route.count >= 2 else { return [] }
        let step = max(1, route.count / 80)
        let sampled = stride(from: 0, to: route.count, by: step).map { route[$0] } + [route[route.count - 1]]
        let midLat = sampled.map(\.latitude).reduce(0, +) / Double(sampled.count)
        let squash = cos(midLat * .pi / 180)
        let xs = sampled.map { $0.longitude * squash }, ys = sampled.map(\.latitude)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
        let span = max(maxX - minX, maxY - minY)
        guard span > 0 else { return [] }
        let offsetX = (span - (maxX - minX)) / 2, offsetY = (span - (maxY - minY)) / 2
        return zip(xs, ys).map { x, y in
            CGPoint(x: (x - minX + offsetX) / span, y: 1 - (y - minY + offsetY) / span)
        }
    }
}
