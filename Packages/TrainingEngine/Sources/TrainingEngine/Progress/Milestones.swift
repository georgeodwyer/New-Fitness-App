import Foundation

/// Milestones (first 10K, sub-25 5K, 100 kg squat, 1,000 km…) and personal bests, worked out
/// from the whole training history so they're the same whenever they're asked for. The app
/// celebrates the ones it hasn't shown yet and keeps them all in the trophy cabinet.
public enum Milestones {
    public enum Family: String, Codable, CaseIterable, Sendable {
        /// First 5K, 10K, half, marathon.
        case distance
        /// Sub-25 5K, sub-50 10K…
        case time
        /// 100 kg squat…
        case lift
        /// 100 runs, 1,000 km, first Hyrox, first plan finished.
        case training

        public var title: String {
            switch self {
            case .distance: return "Distances"
            case .time: return "Time barriers"
            case .lift: return "Lifting"
            case .training: return "Training"
            }
        }
    }

    public struct Milestone: Equatable, Codable, Sendable, Identifiable {
        public var id: String
        public var family: Family
        /// Big text on the medal, e.g. "10K", "SUB 25", "100 KG".
        public var medal: String
        /// Small text under it, e.g. "FIRST EVER", "5K", "SQUAT".
        public var medalCaption: String
        /// "First 10K", "Sub-25 5K", "100 kg squat".
        public var title: String
        /// Milestones that only make sense together (sub-30, sub-25, sub-20 5K) share a group, so
        /// the cabinet shows the next one in each rather than every one.
        public var group: String
    }

    public struct Earned: Equatable, Sendable, Identifiable {
        public var milestone: Milestone
        public var date: Date
        /// "10.04 km in 52:18", "21:42 within a 6.2 km run", "100 kg × 3".
        public var detail: String
        /// The run behind it, when there's one (for its route on the share card).
        public var runId: UUID?
        public var id: String { milestone.id }
    }

    public struct Locked: Equatable, Sendable, Identifiable {
        public var milestone: Milestone
        /// "Longest: 12.0 km", "Best: 52:18", "63 of 100 runs".
        public var progress: String
        public var id: String { milestone.id }
    }

    // MARK: Input

    public struct Run: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var meters: Double
        public var seconds: Double
        /// Fastest time over each standard distance within the run (empty without GPS timing).
        public var bestEfforts: [BestEffortDistance: Double]

        public init(id: UUID, date: Date, meters: Double, seconds: Double, bestEfforts: [BestEffortDistance: Double] = [:]) {
            self.id = id
            self.date = date
            self.meters = meters
            self.seconds = seconds
            self.bestEfforts = bestEfforts
        }
    }

    public struct LiftSet: Equatable, Sendable {
        public var date: Date
        public var exerciseId: String
        public var exerciseName: String
        public var weightKg: Double
        public var reps: Int

        public init(date: Date, exerciseId: String, exerciseName: String, weightKg: Double, reps: Int) {
            self.date = date
            self.exerciseId = exerciseId
            self.exerciseName = exerciseName
            self.weightKg = weightKg
            self.reps = reps
        }
    }

    public struct History: Equatable, Sendable {
        public var runs: [Run]
        public var lifts: [LiftSet]
        /// Full Hyrox simulations done.
        public var hyroxDates: [Date]
        /// Training plans (blocks) seen through to their end.
        public var plansFinished: [Date]

        public init(runs: [Run] = [], lifts: [LiftSet] = [], hyroxDates: [Date] = [], plansFinished: [Date] = []) {
            self.runs = runs
            self.lifts = lifts
            self.hyroxDates = hyroxDates
            self.plansFinished = plansFinished
        }
    }

    // MARK: Catalogue

    private struct DistanceRule { var meters: Double; var effort: BestEffortDistance; var short: String; var name: String }
    private static let distances = [
        DistanceRule(meters: 5000, effort: .fiveK, short: "5K", name: "5K"),
        DistanceRule(meters: 10000, effort: .tenK, short: "10K", name: "10K"),
        DistanceRule(meters: 21097.5, effort: .half, short: "HALF", name: "half marathon"),
        DistanceRule(meters: 42195, effort: .marathon, short: "26.2", name: "marathon")
    ]
    /// Time barriers per distance, slowest first (minutes).
    private static let barriers: [Double: [Double]] = [
        5000: [30, 25, 20],
        10000: [60, 50, 45, 40],
        21097.5: [120, 105, 90],
        42195: [240, 210, 180]
    ]
    private struct LiftRule { var exerciseId: String; var name: String; var short: String; var kilos: [Double] }
    private static let liftRules = [
        LiftRule(exerciseId: "barbell-back-squat", name: "squat", short: "SQUAT", kilos: [60, 100, 140]),
        LiftRule(exerciseId: "barbell-bench-press", name: "bench press", short: "BENCH", kilos: [60, 80, 100]),
        LiftRule(exerciseId: "barbell-deadlift", name: "deadlift", short: "DEADLIFT", kilos: [100, 140, 180])
    ]

    /// "1:45" for 105 minutes, "25" for 25.
    private static func barrierText(_ minutes: Double) -> String {
        minutes >= 60 ? String(format: "%d:%02d", Int(minutes) / 60, Int(minutes) % 60) : "\(Int(minutes))"
    }

    public static var catalogue: [Milestone] {
        var all: [Milestone] = []
        for rule in distances {
            all.append(Milestone(id: "first.\(Int(rule.meters))", family: .distance, medal: rule.short, medalCaption: "FIRST EVER",
                                 title: "First \(rule.name)", group: "first"))
        }
        for rule in distances {
            for minutes in barriers[rule.meters] ?? [] {
                let text = barrierText(minutes)
                all.append(Milestone(id: "sub.\(Int(rule.meters)).\(Int(minutes))", family: .time, medal: "SUB \(text)",
                                     medalCaption: rule.short == "26.2" ? "MARATHON" : rule.short,
                                     title: "Sub-\(text) \(rule.name)", group: "sub.\(Int(rule.meters))"))
            }
        }
        for rule in liftRules {
            for kilos in rule.kilos {
                all.append(Milestone(id: "lift.\(rule.exerciseId).\(Int(kilos))", family: .lift, medal: "\(Int(kilos)) KG",
                                     medalCaption: rule.short, title: "\(Int(kilos)) kg \(rule.name)", group: "lift.\(rule.exerciseId)"))
            }
        }
        all.append(Milestone(id: "training.runs.100", family: .training, medal: "100", medalCaption: "RUNS", title: "100 runs", group: "runs"))
        all.append(Milestone(id: "training.km.1000", family: .training, medal: "1,000", medalCaption: "KM", title: "1,000 km run", group: "km"))
        all.append(Milestone(id: "training.hyrox", family: .training, medal: "HYROX", medalCaption: "FIRST EVER", title: "First Hyrox simulation", group: "hyrox"))
        all.append(Milestone(id: "training.plan", family: .training, medal: "PLAN", medalCaption: "COMPLETE", title: "First plan finished", group: "plan"))
        return all
    }

    // MARK: Evaluation

    /// A whole run counts as a distance when it's within GPS wobble of it.
    static let distanceTolerance = 0.995

    /// Every milestone earned (oldest first) and, for each group, the next one still to get.
    public static func evaluate(_ history: History, units: UnitSystem) -> (earned: [Earned], next: [Locked]) {
        let runs = history.runs.sorted { $0.date < $1.date }
        var earned: [Earned] = []
        var next: [Locked] = []
        let byId = Dictionary(uniqueKeysWithValues: catalogue.map { ($0.id, $0) })
        func milestone(_ id: String) -> Milestone { byId[id]! }
        func km(_ meters: Double) -> String { String(format: "%.1f %@", Units.distance(meters: meters, in: units), Units.distanceUnitLabel(units)) }
        func kmExact(_ meters: Double) -> String { String(format: "%.2f %@", Units.distance(meters: meters, in: units), Units.distanceUnitLabel(units)) }

        // First distances.
        let longest = runs.map(\.meters).max() ?? 0
        for rule in distances {
            let id = "first.\(Int(rule.meters))"
            if let run = runs.first(where: { $0.meters >= rule.meters * distanceTolerance }) {
                earned.append(Earned(milestone: milestone(id), date: run.date,
                                     detail: "\(kmExact(run.meters)) in \(Units.formatMinutesSeconds(run.seconds))", runId: run.id))
            } else if !next.contains(where: { $0.milestone.group == "first" }) {
                next.append(Locked(milestone: milestone(id), progress: longest > 0 ? "Longest: \(km(longest))" : "Not yet"))
            }
        }

        // Time barriers: a best effort within any run, or the whole run when it's that distance.
        for rule in distances {
            func time(of run: Run) -> Double? {
                var best = run.bestEfforts[rule.effort]
                if run.meters >= rule.meters * distanceTolerance, run.meters <= rule.meters * 1.03, run.seconds > 0 {
                    let scaled = run.seconds * rule.meters / run.meters
                    best = min(best ?? scaled, scaled)
                }
                return best
            }
            let bestEver = runs.compactMap(time).min()
            for minutes in barriers[rule.meters] ?? [] {
                let id = "sub.\(Int(rule.meters)).\(Int(minutes))"
                if let run = runs.first(where: { (time(of: $0) ?? .infinity) < minutes * 60 }), let seconds = time(of: run) {
                    let detail = run.meters <= rule.meters * 1.03
                        ? "\(Units.formatMinutesSeconds(seconds))"
                        : "\(Units.formatMinutesSeconds(seconds)) within a \(km(run.meters)) run"
                    earned.append(Earned(milestone: milestone(id), date: run.date, detail: detail, runId: run.id))
                } else {
                    next.append(Locked(milestone: milestone(id), progress: bestEver.map { "Best: \(Units.formatMinutesSeconds($0))" } ?? "No \(rule.short == "26.2" ? "marathon" : rule.name) yet"))
                    break
                }
            }
        }

        // Lifts: the weight lifted for at least one rep.
        let lifts = history.lifts.sorted { $0.date < $1.date }
        for rule in liftRules {
            let sets = lifts.filter { $0.exerciseId == rule.exerciseId && $0.reps >= 1 && $0.weightKg > 0 }
            let heaviest = sets.map(\.weightKg).max()
            for kilos in rule.kilos {
                let id = "lift.\(rule.exerciseId).\(Int(kilos))"
                if let set = sets.first(where: { $0.weightKg >= kilos - 0.01 }) {
                    earned.append(Earned(milestone: milestone(id), date: set.date, detail: "\(Self.kilos(set.weightKg)) × \(set.reps)"))
                } else {
                    next.append(Locked(milestone: milestone(id), progress: heaviest.map { "Best: \(Self.kilos($0))" } ?? "Not yet"))
                    break
                }
            }
        }

        // Training.
        if runs.count >= 100 {
            earned.append(Earned(milestone: milestone("training.runs.100"), date: runs[99].date, detail: "Your 100th run"))
        } else {
            next.append(Locked(milestone: milestone("training.runs.100"), progress: "\(runs.count) of 100 runs"))
        }
        var total = 0.0
        if let run = runs.first(where: { total += $0.meters; return total >= 1_000_000 }) {
            earned.append(Earned(milestone: milestone("training.km.1000"), date: run.date, detail: "1,000 km all-time"))
        } else {
            let done = Units.distance(meters: runs.reduce(0) { $0 + $1.meters }, in: .metric)
            next.append(Locked(milestone: milestone("training.km.1000"), progress: "\(Int(done)) of 1,000 km"))
        }
        if let date = history.hyroxDates.min() {
            earned.append(Earned(milestone: milestone("training.hyrox"), date: date, detail: "All eight stations and eight runs"))
        } else {
            next.append(Locked(milestone: milestone("training.hyrox"), progress: "Not yet"))
        }
        if let date = history.plansFinished.min() {
            earned.append(Earned(milestone: milestone("training.plan"), date: date, detail: "Every week of the block, start to finish"))
        } else {
            next.append(Locked(milestone: milestone("training.plan"), progress: "Not yet"))
        }

        return (earned.sorted { $0.date < $1.date }, next)
    }

    static func kilos(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value)) kg" : String(format: "%.1f kg", value)
    }
}

// MARK: - Personal bests

/// Personal bests: the fastest time over each standard distance, the longest run and the
/// heaviest weight per exercise, and every time one was beaten.
public enum PersonalBests {
    public enum Kind: Equatable, Hashable, Sendable {
        case distance(BestEffortDistance)
        case longestRun
        case lift(exerciseId: String)
    }

    public struct Best: Equatable, Sendable, Identifiable {
        public var kind: Kind
        /// "5K", "Longest run", "Barbell Back Squat".
        public var name: String
        public var date: Date
        /// Seconds, metres or kilograms.
        public var value: Double
        /// The best it beat (nil for the first one ever).
        public var previous: Double?
        /// Reps of the set, for lifts.
        public var reps: Int?
        public var runId: UUID?

        /// Stable id for this particular best (kind and value), so it's celebrated once.
        public var id: String {
            switch kind {
            case .distance(let distance): return "pb.run.\(Int(distance.meters)).\(Int(value.rounded()))"
            case .longestRun: return "pb.longest.\(Int(value.rounded()))"
            case .lift(let exercise): return "pb.lift.\(exercise).\(Int((value * 10).rounded()))"
            }
        }

        /// Shorter is better for times; more is better for distance and weight.
        public var lowerIsBetter: Bool {
            if case .distance = kind { return true }
            return false
        }

        public func valueText(units: UnitSystem) -> String { Self.text(value, kind: kind, reps: reps, units: units) }

        /// "▼ 0:38", "+1.2 km", "+5 kg"; nil for a first one.
        public func improvementText(units: UnitSystem) -> String? {
            guard let previous else { return nil }
            switch kind {
            case .distance: return "▼ \(Units.formatMinutesSeconds(previous - value))"
            case .longestRun: return String(format: "+%.1f %@", Units.distance(meters: value - previous, in: units), Units.distanceUnitLabel(units))
            case .lift: return "+\(Milestones.kilos(value - previous))"
            }
        }

        public func previousText(units: UnitSystem) -> String? {
            previous.map { Self.text($0, kind: kind, reps: nil, units: units) }
        }

        static func text(_ value: Double, kind: Kind, reps: Int?, units: UnitSystem) -> String {
            switch kind {
            case .distance: return Units.formatMinutesSeconds(value)
            case .longestRun: return String(format: "%.2f %@", Units.distance(meters: value, in: units), Units.distanceUnitLabel(units))
            case .lift: return reps.map { "\(Milestones.kilos(value)) × \($0)" } ?? Milestones.kilos(value)
            }
        }
    }

    /// Every best beaten, oldest first. The first effort over a distance (or first set of an
    /// exercise) sets the bar quietly: only beating it counts. Tiny improvements (under 1 s,
    /// 50 m or 0.5 kg) don't count, so GPS wobble can't make a new "best".
    public static func history(_ history: Milestones.History) -> [Best] {
        var events: [Best] = []
        let runs = history.runs.sorted { $0.date < $1.date }
        for distance in BestEffortDistance.allCases {
            var best: Double?
            for run in runs {
                guard let seconds = run.bestEfforts[distance], seconds > 0 else { continue }
                if let current = best {
                    if seconds < current - 1 {
                        events.append(Best(kind: .distance(distance), name: distance.displayName, date: run.date, value: seconds,
                                           previous: current, runId: run.id))
                        best = seconds
                    }
                } else {
                    best = seconds
                }
            }
        }
        var longest: Double?
        for run in runs where run.meters > 0 {
            if let current = longest {
                if run.meters > current + 50 {
                    events.append(Best(kind: .longestRun, name: "Longest run", date: run.date, value: run.meters, previous: current, runId: run.id))
                    longest = run.meters
                }
            } else {
                longest = run.meters
            }
        }
        var heaviest: [String: Double] = [:]
        // One best per exercise per session: the heaviest set of the day.
        let sessions = Dictionary(grouping: history.lifts.filter { $0.weightKg > 0 && $0.reps >= 1 }) {
            "\($0.exerciseId)|\(Int($0.date.timeIntervalSince1970 / 3600))"
        }.values.compactMap { sets in sets.max { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) } }
        for set in sessions.sorted(by: { $0.date < $1.date }) {
            if let current = heaviest[set.exerciseId] {
                if set.weightKg >= current + 0.5 {
                    events.append(Best(kind: .lift(exerciseId: set.exerciseId), name: set.exerciseName, date: set.date,
                                       value: set.weightKg, previous: current, reps: set.reps))
                    heaviest[set.exerciseId] = set.weightKg
                }
            } else {
                heaviest[set.exerciseId] = set.weightKg
            }
        }
        return events.sorted { $0.date < $1.date }
    }

    /// The current best of each kind (the latest beaten one, or the first effort when never beaten).
    public static func current(_ history: Milestones.History) -> [Best] {
        var bests: [Kind: Best] = [:]
        let runs = history.runs.sorted { $0.date < $1.date }
        for distance in BestEffortDistance.allCases {
            if let run = runs.filter({ ($0.bestEfforts[distance] ?? 0) > 0 }).min(by: { $0.bestEfforts[distance]! < $1.bestEfforts[distance]! }) {
                bests[.distance(distance)] = Best(kind: .distance(distance), name: distance.displayName, date: run.date,
                                                  value: run.bestEfforts[distance]!, runId: run.id)
            }
        }
        if let run = runs.max(by: { $0.meters < $1.meters }), run.meters > 0 {
            bests[.longestRun] = Best(kind: .longestRun, name: "Longest run", date: run.date, value: run.meters, runId: run.id)
        }
        for set in history.lifts where set.weightKg > 0 && set.reps >= 1 {
            let kind = Kind.lift(exerciseId: set.exerciseId)
            if let existing = bests[kind], existing.value >= set.weightKg { continue }
            bests[kind] = Best(kind: kind, name: set.exerciseName, date: set.date, value: set.weightKg, reps: set.reps)
        }
        // Fill in what each beat, from the history.
        let beaten = Self.history(history)
        return bests.values.map { best in
            var best = best
            best.previous = beaten.last { $0.kind == best.kind && $0.value == best.value }?.previous
            return best
        }
        .sorted { $0.date > $1.date }
    }
}
