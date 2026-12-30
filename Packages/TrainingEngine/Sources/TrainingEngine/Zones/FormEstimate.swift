import Foundation

/// Current fitness (a VDOT) from recent training, so race predictions follow progress:
/// best efforts over 1 km or more, and interval reps run against their targets. Older efforts
/// count a little less, and a spell of much less running than usual eases it back, so it shows
/// what you can do now rather than at your best moment of the last six weeks.
public enum FormEstimate {
    /// One rep of a session: the pace run and the pace it was set at.
    public struct Rep: Equatable, Sendable {
        public var pace: Pace
        /// The middle of the rep's target range.
        public var target: Pace

        public init(pace: Pace, target: Pace) {
            self.pace = pace
            self.target = target
        }
    }

    /// What one run tells us.
    public struct Evidence: Equatable, Sendable {
        public var date: Date
        /// Fastest times this run covered each standard distance in.
        public var bestEfforts: [BestEffortDistance: Double]
        /// Average pace of each interval rep (VO2max reps), when the run had them and no targets are known.
        public var intervalRepPaces: [Pace]
        /// Reps run against a target pace (10K pace, 5K pace, intervals…).
        public var reps: [Rep]

        public init(date: Date, bestEfforts: [BestEffortDistance: Double], intervalRepPaces: [Pace] = [], reps: [Rep] = []) {
            self.date = date
            self.bestEfforts = bestEfforts
            self.intervalRepPaces = intervalRepPaces
            self.reps = reps
        }
    }

    /// One fitness signal that went into the estimate, for "what this is based on".
    public struct Signal: Equatable, Codable, Sendable {
        public enum Kind: Equatable, Codable, Sendable {
            /// A best effort within a run, e.g. 5 km in 21:30.
            case bestEffort(meters: Double, seconds: Double)
            /// Reps run against their targets: how much quicker (negative: slower) than set, in %.
            case reps(count: Int, percentQuicker: Double)
            /// Interval reps with no targets known.
            case intervals(count: Int)
        }
        public var date: Date
        public var kind: Kind
        public var vdot: Double

        public init(date: Date, kind: Kind, vdot: Double) {
            self.date = date
            self.kind = kind
            self.vdot = vdot
        }
    }

    /// How much running there's been: the last two weeks against the six weeks before.
    public struct Volume: Equatable, Codable, Sendable {
        public var recentKmPerWeek: Double
        public var usualKmPerWeek: Double

        public init(recentKmPerWeek: Double, usualKmPerWeek: Double) {
            self.recentKmPerWeek = recentKmPerWeek
            self.usualKmPerWeek = usualKmPerWeek
        }
    }

    public struct Result: Equatable, Sendable {
        public var vdot: Double
        /// How many runs backed it up.
        public var sessions: Int
        /// The signals it was worked out from (the best ones, newest first).
        public var basis: [Signal] = []
        /// How much it was eased for running less than usual (0.02 = 2%).
        public var consistencyEase: Double = 0
    }

    /// The most an effort's age takes off it: one six weeks old counts 2% less than one today.
    public static let maxAgeDiscount = 0.02
    /// The most running much less than usual takes off: 2%.
    public static let maxConsistencyEase = 0.02

    /// Easing for the last two weeks' running against usual: none down to 70% of usual, then
    /// up to 2% for no running at all. Nothing until there's a usual week of at least 5 km.
    public static func consistencyEase(_ volume: Volume?) -> Double {
        guard let volume, volume.usualKmPerWeek >= 5 else { return 0 }
        let ratio = max(volume.recentKmPerWeek, 0) / volume.usualKmPerWeek
        guard ratio < 0.7 else { return 0 }
        return min(maxConsistencyEase, (0.7 - ratio) / 0.7 * maxConsistencyEase)
    }

    /// Oxygen cost of running at a pace (ml/kg/min).
    static func oxygenCost(_ pace: Pace) -> Double {
        let velocity = 60_000 / max(pace.secondsPerKm, 1) // metres per minute
        return -4.60 + 0.182258 * velocity + 0.000104 * velocity * velocity
    }

    /// VDOT the oxygen cost of a pace implies when run at `fractionOfMax` of VO2max.
    static func vdot(pace: Pace, fractionOfMax: Double) -> Double {
        oxygenCost(pace) / fractionOfMax
    }

    /// Fitness that reps run against their targets imply: targets come from the current fitness,
    /// so reps run 3% quicker than set (in oxygen cost) mean fitness about 3% higher, whatever the
    /// zone (10K pace, 5K pace or VO2max). The middle rep counts, so one fast or slow rep can't swing it.
    static func vdot(reps: [Rep], current: Double) -> Double? {
        let ratios = reps.compactMap { rep -> Double? in
            let target = oxygenCost(rep.target)
            return target > 0 ? oxygenCost(rep.pace) / target : nil
        }.sorted()
        guard ratios.count >= 3 else { return nil }
        return current * ratios[ratios.count / 2]
    }

    /// The best signals from the last six weeks (up to three within 3% of the best, averaged),
    /// older ones counting a little less, eased back when recent running is well below usual,
    /// and held within 5% of the current figure so one odd run can't swing it. nil with fewer
    /// than two signals.
    public static func estimate(_ runs: [Evidence], current: Double, now: Date, volume: Volume? = nil) -> Result? {
        let window = 42.0 * 86_400
        let from = now.addingTimeInterval(-window)
        var candidates: [Signal] = []
        var sessions = 0
        for run in runs where run.date >= from && run.date <= now {
            var found = false
            // Older efforts count a little less (up to 2% at six weeks).
            let age = 1 - maxAgeDiscount * min(max(now.timeIntervalSince(run.date) / window, 0), 1)
            // Training efforts aren't races: 5K and longer count as they are, shorter ones
            // (a fast km within a session) are discounted.
            for (distance, seconds) in run.bestEfforts where seconds > 0 {
                let raw = PaceZones.vdot(for: RaceResult(distanceMeters: distance.meters, timeSeconds: seconds))
                let value = distance.meters >= 5000 ? raw : raw * 0.95
                if value > 20 && value < 90 {
                    candidates.append(Signal(date: run.date, kind: .bestEffort(meters: distance.meters, seconds: seconds), vdot: value * age))
                    found = true
                }
            }
            // Reps against their targets.
            if let value = vdot(reps: run.reps, current: current), value > 20 && value < 90 {
                let quicker = (value / current - 1) * 100
                candidates.append(Signal(date: run.date, kind: .reps(count: run.reps.count, percentQuicker: quicker), vdot: value * age))
                found = true
            } else if run.intervalRepPaces.count >= 3 {
                // No targets known: interval reps sit at about 98% of VO2max.
                let sorted = run.intervalRepPaces.map(\.secondsPerKm).sorted()
                let median = sorted[sorted.count / 2]
                let value = vdot(pace: Pace(secondsPerKm: median), fractionOfMax: 0.98)
                if value > 20 && value < 90 {
                    candidates.append(Signal(date: run.date, kind: .intervals(count: run.intervalRepPaces.count), vdot: value * age))
                    found = true
                }
            }
            if found { sessions += 1 }
        }
        guard candidates.count >= 2, sessions >= 1 else { return nil }
        // Most runs aren't flat out, so only efforts close to the best one count.
        let best = candidates.map(\.vdot).max() ?? 0
        let top = Array(candidates.filter { $0.vdot >= best * 0.97 }.sorted { $0.vdot > $1.vdot }.prefix(3))
        let average = top.map(\.vdot).reduce(0, +) / Double(top.count)
        let ease = consistencyEase(volume)
        let held = min(max(average * (1 - ease), current * 0.95), current * 1.05)
        return Result(vdot: held, sessions: sessions, basis: top.sorted { $0.date > $1.date }, consistencyEase: ease)
    }
}
