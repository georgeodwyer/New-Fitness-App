import Foundation

/// A logged set, for comparing a gym session against its plan.
public struct DoneSet: Equatable, Sendable {
    /// The exercise's place in the session (a swapped exercise keeps its place).
    public var exerciseOrder: Int
    public var name: String
    public var weightKg: Double?
    public var reps: Int
    public var completed: Bool

    public init(exerciseOrder: Int, name: String, weightKg: Double?, reps: Int, completed: Bool) {
        self.exerciseOrder = exerciseOrder
        self.name = name
        self.weightKg = weightKg
        self.reps = reps
        self.completed = completed
    }
}

/// A gym session against its plan, exercise by exercise, like a run's planned vs actual.
public struct StrengthPlanComparison: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// Every set at the planned weight and reps.
        case asPlanned
        /// Heavier than planned (or more sets).
        case beyond
        /// Fewer sets, or reps short of the range.
        case short
        case skipped
        /// Not in the plan.
        case added
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public var id: Int
        public var name: String
        /// The planned exercise when another was done in its place.
        public var plannedName: String?
        public var plannedSets: Int
        public var plannedReps: RepRange?
        public var plannedWeightKg: Double?
        public var doneSets: Int
        /// Fewest reps in a done set.
        public var doneReps: Int?
        /// Most reps in a done set.
        public var doneRepsMax: Int?
        public var doneWeightKg: Double?
        public var status: Status
    }

    public var rows: [Row]
    public var plannedSets: Int
    /// Planned sets done (extra sets and added exercises don't count).
    public var setsDone: Int

    public var share: Double { plannedSets > 0 ? Double(setsDone) / Double(plannedSets) : 0 }

    public static func compare(planned: [ExercisePrescription], done: [DoneSet]) -> StrengthPlanComparison {
        let completed = done.filter(\.completed)
        let byOrder = Dictionary(grouping: completed, by: \.exerciseOrder)
        var rows: [Row] = []
        var counted = 0
        for (order, plan) in planned.enumerated() {
            let sets = byOrder[order] ?? []
            let name = done.first { $0.exerciseOrder == order }?.name ?? plan.name
            let weights = sets.compactMap(\.weightKg).filter { $0 > 0 }
            let top = weights.max()
            let minReps = sets.map(\.reps).min()
            counted += min(sets.count, plan.sets)
            let status: Status
            if sets.isEmpty {
                status = .skipped
            } else if sets.count < plan.sets || (minReps ?? 0) < plan.repRange.lower {
                status = .short
            } else if let planWeight = plan.weightKg, planWeight > 0, let top, top > planWeight + 0.01 {
                status = .beyond
            } else if let planWeight = plan.weightKg, planWeight > 0, let top, top < planWeight - 0.01 {
                status = .short
            } else {
                status = sets.count > plan.sets ? .beyond : .asPlanned
            }
            rows.append(Row(id: order, name: name, plannedName: name == plan.name ? nil : plan.name, plannedSets: plan.sets,
                            plannedReps: plan.repRange, plannedWeightKg: plan.weightKg, doneSets: sets.count, doneReps: minReps,
                            doneRepsMax: sets.map(\.reps).max(), doneWeightKg: top, status: status))
        }
        for order in byOrder.keys.sorted() where order >= planned.count {
            let sets = byOrder[order] ?? []
            rows.append(Row(id: order, name: sets.first?.name ?? "Exercise", plannedName: nil, plannedSets: 0, plannedReps: nil,
                            plannedWeightKg: nil, doneSets: sets.count, doneReps: sets.map(\.reps).min(),
                            doneRepsMax: sets.map(\.reps).max(), doneWeightKg: sets.compactMap(\.weightKg).filter { $0 > 0 }.max(), status: .added))
        }
        return StrengthPlanComparison(rows: rows, plannedSets: planned.reduce(0) { $0 + $1.sets }, setsDone: counted)
    }
}
