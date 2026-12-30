import Foundation
import SwiftData
import TrainingEngine

/// Something worth celebrating: a milestone earned or a personal best beaten.
enum Trophy: Identifiable, Equatable {
    case milestone(Milestones.Earned)
    case best(PersonalBests.Best)

    var id: String {
        switch self {
        case .milestone(let earned): return earned.milestone.id
        case .best(let best): return best.id
        }
    }

    var date: Date {
        switch self {
        case .milestone(let earned): return earned.date
        case .best(let best): return best.date
        }
    }

    var runId: UUID? {
        switch self {
        case .milestone(let earned): return earned.runId
        case .best(let best): return best.runId
        }
    }

    /// "First 10K", "New 5K PB", "New PB · Back Squat".
    var title: String {
        switch self {
        case .milestone(let earned): return earned.milestone.title
        case .best(let best):
            switch best.kind {
            case .distance: return "New \(best.name) PB"
            case .longestRun: return "Longest run ever"
            case .lift: return "New PB · \(best.name)"
            }
        }
    }
}

/// The moment after a session (or opening the app after a watch run): anything new to celebrate.
struct Celebration: Identifiable, Equatable {
    var main: Trophy
    /// Anything else earned in the same session.
    var others: [Trophy]
    var id: String { main.id }
}

/// Works out milestones and personal bests from the whole history, remembers which have been
/// celebrated, and offers the new ones once.
@MainActor
enum MilestoneService {
    private static let seenKey = "milestones.seen"
    private static let readyKey = "milestones.ready"
    /// Only things from the last few days are celebrated (older ones just go in the cabinet).
    static let celebrateWithin: TimeInterval = 3 * 86_400

    /// Best efforts per run, kept for the session (working them out from a route is slow).
    private static var effortCache: [UUID: [BestEffortDistance: Double]] = [:]

    private static let hyroxStations: Set<FunctionalStation.Kind> = [.ski, .sledPush, .sledPull, .burpeeBroadJumps, .row,
                                                                       .farmersCarry, .sandbagLunges, .wallBalls]

    static func history(in context: ModelContext, now: Date = .now) -> Milestones.History {
        let runs = ((try? context.fetch(FetchDescriptor<RunLogModel>(predicate: #Predicate { $0.isFinished && $0.deletedAt == nil }))) ?? [])
            .filter(\.countsTowardsHistory)
        let historyRuns = runs.map { run -> Milestones.Run in
            var efforts: [BestEffortDistance: Double] = [:]
            if run.distanceMeters >= BestEffortDistance.oneKilometre.meters, !run.isImportedFromStrava {
                if let cached = effortCache[run.id] {
                    efforts = cached
                } else {
                    efforts = RunAnalysis.bestEfforts(route: run.route)
                    effortCache[run.id] = efforts
                }
            }
            return Milestones.Run(id: run.id, date: run.startedAt, meters: run.distanceMeters, seconds: run.durationSeconds, bestEfforts: efforts)
        }
        let logs = (try? context.fetch(FetchDescriptor<StrengthLogModel>(predicate: #Predicate { $0.isFinished && $0.deletedAt == nil }))) ?? []
        var lifts: [Milestones.LiftSet] = []
        var hyrox: [Date] = []
        for log in logs {
            if let functional = log.functional {
                let kinds = Set(functional.workout.stations.map(\.kind))
                if hyroxStations.isSubset(of: kinds) { hyrox.append(log.startedAt) }
                continue
            }
            for set in log.sets where set.deletedAt == nil && set.isCompleted && !set.isBodyweight && set.actualWeightKg > 0 && set.actualReps > 0 {
                lifts.append(Milestones.LiftSet(date: set.completedAt ?? log.startedAt, exerciseId: set.exerciseId,
                                                exerciseName: set.exerciseName.isEmpty ? set.exerciseId : set.exerciseName,
                                                weightKg: set.actualWeightKg, reps: set.actualReps))
            }
        }
        let plans = ((try? context.fetch(FetchDescriptor<TrainingPlanModel>(predicate: #Predicate { $0.deletedAt == nil }))) ?? [])
            .compactMap(\.endDate).filter { $0 <= now }
        return Milestones.History(runs: historyRuns, lifts: lifts, hyroxDates: hyrox, plansFinished: plans)
    }

    /// Everything new since the last check, ready to celebrate (nil when there's nothing).
    /// The very first time, everything already earned is put in the cabinet quietly.
    static func check(in context: ModelContext, units: UnitSystem, now: Date = .now) -> Celebration? {
        let data = Self.history(in: context, now: now)
        let earned = Milestones.evaluate(data, units: units).earned.map(Trophy.milestone)
        let bests = PersonalBests.history(data).map(Trophy.best)
        let all = earned + bests
        let defaults = UserDefaults.standard
        var seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        guard defaults.bool(forKey: readyKey) else {
            defaults.set(all.map(\.id), forKey: seenKey)
            defaults.set(true, forKey: readyKey)
            return nil
        }
        let fresh = all.filter { !seen.contains($0.id) && $0.date >= now.addingTimeInterval(-celebrateWithin) }
        seen.formUnion(all.map(\.id))
        defaults.set(Array(seen), forKey: seenKey)
        guard !fresh.isEmpty else { return nil }
        let ordered = fresh.sorted { rank($0) < rank($1) }
        return Celebration(main: ordered[0], others: Array(ordered.dropFirst()))
    }

    /// Milestones first (first distances, then time barriers, lifts, training), then bests
    /// (race distances before longest run before lifts), bigger improvements first.
    private static func rank(_ trophy: Trophy) -> Double {
        switch trophy {
        case .milestone(let earned):
            return Double(Milestones.Family.allCases.firstIndex(of: earned.milestone.family) ?? 0)
        case .best(let best):
            let improvement = best.previous.map { abs($0 - best.value) / max($0, 1) } ?? 0
            switch best.kind {
            case .distance(let distance): return 10 + (distance.meters >= 5000 ? 0 : 1) - improvement
            case .longestRun: return 12 - improvement
            case .lift: return 13 - improvement
            }
        }
    }

    /// The trophy cabinet: every milestone earned, the next ones to go for, and current bests.
    struct Cabinet {
        var earned: [Milestones.Earned]
        var next: [Milestones.Locked]
        var bests: [PersonalBests.Best]
        /// How each best has come down (or up) over time, oldest first, for the PB chart.
        var bestHistory: [PersonalBests.Best]
    }

    static func cabinet(in context: ModelContext, units: UnitSystem) -> Cabinet {
        let data = Self.history(in: context)
        let result = Milestones.evaluate(data, units: units)
        return Cabinet(earned: result.earned, next: result.next, bests: PersonalBests.current(data),
                       bestHistory: PersonalBests.history(data))
    }

    /// A run's route, for the medal card.
    static func route(runId: UUID?, in context: ModelContext) -> [RoutePoint] {
        guard let runId else { return [] }
        let descriptor = FetchDescriptor<RunLogModel>(predicate: #Predicate { $0.id == runId })
        return (try? context.fetch(descriptor).first?.route) ?? []
    }
}
