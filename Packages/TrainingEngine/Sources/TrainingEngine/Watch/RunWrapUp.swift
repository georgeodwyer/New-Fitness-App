import Foundation

/// The run summary shown on the watch when a run ends (built on the watch for its own runs,
/// sent by the phone for runs it recorded): totals, each part against its target, and the
/// route's outline. Small enough for one watch message.
public struct RunWrapUp: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        /// "Rep 2", else the part's name ("Warm-up", "Steady", "Tempo").
        public var title: String
        public var target: PaceRange?
        public var pace: Pace?
        /// Where the pace fell against the target; nil with no target, a guide-only target or no pace.
        public var position: PaceRange.Position?

        public init(title: String, target: PaceRange?, pace: Pace?, position: PaceRange.Position?) {
            self.title = title
            self.target = target
            self.pace = pace
            self.position = position
        }
    }

    public var runId: UUID?
    public var title: String
    public var units: UnitSystem
    public var distanceMeters: Double
    public var durationSeconds: Double
    public var averagePace: Pace?
    public var averageHeartRate: Double?
    public var timeInTargetFraction: Double?
    public var parts: [Part]
    /// The route in a unit square, north up (empty indoors or without GPS).
    public var outline: [RouteOutlinePoints.Point]

    /// Seconds per km either side of a target that still count as on target.
    public static let leewaySecondsPerKm = 5.0

    public init(runId: UUID?, title: String, units: UnitSystem, summary: RunSummary) {
        self.runId = runId
        self.title = title
        self.units = units
        distanceMeters = summary.distanceMeters
        durationSeconds = summary.durationSeconds
        averagePace = summary.averagePace
        averageHeartRate = summary.averageHeartRate
        timeInTargetFraction = summary.timeInTargetFraction
        parts = Self.parts(summary.segments)
        outline = RouteOutlinePoints.outline(summary.route)
    }

    /// Every part that was run. With several reps, the recoveries between them are left out
    /// (they'd crowd a small screen) and the reps are numbered.
    static func parts(_ results: [SegmentResult]) -> [Part] {
        let ran = results.filter { $0.durationSeconds >= 1 }
        let reps = ran.filter { $0.segment.kind == .work }.count
        var rep = 0
        var parts: [Part] = []
        for result in ran {
            let segment = result.segment
            if reps > 1, segment.kind == .recovery { continue }
            let title: String
            if segment.kind == .work, reps > 1 {
                rep += 1
                title = "Rep \(rep)"
            } else {
                title = segment.label ?? segment.kind.wrapUpName
            }
            var position: PaceRange.Position?
            if let target = segment.targetPace, segment.paceIsGuide != true, let pace = result.averagePace {
                position = target.position(of: pace, toleranceSecondsPerKm: leewaySecondsPerKm)
            }
            parts.append(Part(title: title, target: segment.targetPace, pace: result.averagePace, position: position))
        }
        return Array(parts.prefix(40))
    }
}

extension SegmentKind {
    var wrapUpName: String {
        switch self {
        case .warmUp: return "Warm-up"
        case .work: return "Effort"
        case .recovery: return "Recovery"
        case .coolDown: return "Cool-down"
        case .steady: return "Steady"
        }
    }
}

/// A route's shape for drawing small (feed cards, the watch).
public enum RouteOutlinePoints {
    public struct Point: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// At most `maxPoints` points, scaled to a unit square keeping the route's shape
    /// (longitude shrunk by latitude), centred, y down.
    public static func outline(_ route: [RoutePoint], maxPoints: Int = 80) -> [Point] {
        guard route.count >= 2 else { return [] }
        let step = max(1, route.count / maxPoints)
        let sampled = stride(from: 0, to: route.count, by: step).map { route[$0] } + [route[route.count - 1]]
        let midLat = sampled.map(\.latitude).reduce(0, +) / Double(sampled.count)
        let squash = cos(midLat * .pi / 180)
        let xs = sampled.map { $0.longitude * squash }, ys = sampled.map(\.latitude)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
        let span = max(maxX - minX, maxY - minY)
        guard span > 0 else { return [] }
        let offsetX = (span - (maxX - minX)) / 2, offsetY = (span - (maxY - minY)) / 2
        return zip(xs, ys).map { x, y in
            Point(x: (x - minX + offsetX) / span, y: 1 - (y - minY + offsetY) / span)
        }
    }
}
