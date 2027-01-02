import Foundation

/// Splits timed on moving time only, as Strava does: time spent standing still (at a crossing,
/// tying a lace) is left out.
public struct MovingSplits: Equatable, Sendable {
    /// Moving seconds for each full km (or mile).
    public var splits: [Double]
    /// The last part-km as a share of one (0.8 for 0.8 km), and its moving seconds.
    public var finalFraction: Double
    public var finalSeconds: Double
    public var movingSeconds: Double
    public var stoppedSeconds: Double
}

extension RunAnalysis {
    /// Slower than this (metres a second, a slow shuffle is about 1.5) counts as standing still.
    /// It sits above the drift GPS shows when you're stood still.
    public static let stoppedSpeed = 0.6

    /// Splits on moving time from the route. `totalMeters` is the run's distance (which can
    /// include step-counter stretches the route doesn't have); the route is scaled to it so the
    /// km marks land where the run's own splits put them.
    public static func movingSplits(route: [RoutePoint], unitMeters: Double, totalMeters: Double? = nil) -> MovingSplits? {
        guard route.count > 1, unitMeters > 0 else { return nil }
        var legs: [(meters: Double, seconds: Double, moving: Bool)] = []
        for index in 1..<route.count {
            let a = route[index - 1], b = route[index]
            let seconds = b.elapsed - a.elapsed
            guard seconds > 0 else { continue }
            let meters = Geo.distance(a.latitude, a.longitude, b.latitude, b.longitude)
            legs.append((meters, seconds, meters / seconds >= stoppedSpeed))
        }
        let movingMeters = legs.filter(\.moving).map(\.meters).reduce(0, +)
        guard movingMeters > 0 else { return nil }
        var scale = 1.0
        if let totalMeters, totalMeters > 0 {
            let ratio = totalMeters / movingMeters
            if ratio > 0.8 && ratio < 1.25 { scale = ratio }
        }

        var splits: [Double] = []
        var covered = 0.0, splitSeconds = 0.0, next = unitMeters
        var moving = 0.0, stopped = 0.0
        for leg in legs {
            guard leg.moving else { stopped += leg.seconds; continue }
            moving += leg.seconds
            var meters = leg.meters * scale, seconds = leg.seconds
            while covered + meters >= next {
                let share = (next - covered) / meters
                splitSeconds += seconds * share
                splits.append(splitSeconds)
                seconds -= seconds * share
                meters -= next - covered
                covered = next
                next += unitMeters
                splitSeconds = 0
            }
            covered += meters
            splitSeconds += seconds
        }
        return MovingSplits(splits: splits, finalFraction: covered / unitMeters - Double(splits.count),
                            finalSeconds: splitSeconds, movingSeconds: moving, stoppedSeconds: stopped)
    }
}
