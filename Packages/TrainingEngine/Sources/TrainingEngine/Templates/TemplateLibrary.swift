import Foundation

public enum TemplateError: Error, Equatable {
    case missingResource(String)
    case invalid(String)
}

/// All data-driven training templates. Loaded from the JSON files bundled in the
/// engine (`Resources/`), so programmes can be tweaked without code changes.
public struct TemplateLibrary: Sendable {
    public var runWorkouts: [RunWorkoutTemplate]
    public var exercises: [ExerciseDefinition]
    public var strength: StrengthProgrammeFile
    public var rules: PlanRules
    /// Programmes written by the coach (goals without one use the rule-based planner).
    public var programmes: ProgrammeFile

    public init(runWorkouts: [RunWorkoutTemplate], exercises: [ExerciseDefinition], strength: StrengthProgrammeFile, rules: PlanRules,
                programmes: ProgrammeFile = .empty) {
        self.runWorkouts = runWorkouts
        self.exercises = exercises
        self.strength = strength
        self.rules = rules
        self.programmes = programmes
    }

    /// Loads the templates shipped with the app.
    public static func bundled() throws -> TemplateLibrary {
        try TemplateLibrary(
            runWorkouts: load(RunWorkoutFile.self, "run_workouts").workouts,
            exercises: load(ExerciseFile.self, "exercises").exercises,
            strength: load(StrengthProgrammeFile.self, "strength_programmes"),
            rules: load(PlanRules.self, "plan_rules"),
            programmes: bundledProgrammes()
        )
    }

    /// Loads templates from JSON data (e.g. a remote override in future).
    public static func decode(runWorkouts: Data, exercises: Data, strength: Data, rules: Data) throws -> TemplateLibrary {
        let decoder = JSONDecoder()
        return try TemplateLibrary(
            runWorkouts: decoder.decode(RunWorkoutFile.self, from: runWorkouts).workouts,
            exercises: decoder.decode(ExerciseFile.self, from: exercises).exercises,
            strength: decoder.decode(StrengthProgrammeFile.self, from: strength),
            rules: decoder.decode(PlanRules.self, from: rules)
        )
    }

    private static func load<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw TemplateError.missingResource(name)
        }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    // MARK: Lookups

    /// Progression list of workouts for a type and level (falls back to the nearest level).
    public func workouts(type: RunSessionType, level: ExperienceLevel) -> [RunWorkoutTemplate] {
        let exact = runWorkouts.filter { $0.type == type && $0.level == level }
        if !exact.isEmpty { return exact }
        return runWorkouts.filter { $0.type == type }
    }

    /// The best exercise for a movement pattern given the user's equipment.
    public func exercise(pattern: String, equipment: Equipment) -> ExerciseDefinition? {
        exercises.first { $0.pattern == pattern && $0.libraryOnly != true && equipment.allows($0.requires) }
    }

    public func exercise(id: String) -> ExerciseDefinition? {
        exercises.first { $0.id == id }
    }

    /// Close swaps for an exercise the runner can't get on: the same movement first, then the
    /// same muscle, then the same kit, all doable with their equipment.
    /// The same movement on other kit your equipment allows, this one included, in a fixed
    /// order (barbell, dumbbell, machine, cable, …). Empty when there's no other version.
    public func variants(of id: String, equipment: Equipment) -> [ExerciseDefinition] {
        guard let group = exercise(id: id)?.variant else { return [] }
        let order = ["Barbell", "Dumbbell", "Machine", "Cable", "Smith", "Band", "Bodyweight"]
        let found = exercises.filter { $0.variant == group && ($0.id == id || equipment.allows($0.requires)) }
            .sorted { (order.firstIndex(of: $0.kitName) ?? 9) < (order.firstIndex(of: $1.kitName) ?? 9) }
        return found.count > 1 ? found : []
    }

    public func alternatives(to id: String, equipment: Equipment, limit: Int = 8) -> [ExerciseDefinition] {
        guard let current = exercise(id: id) else { return [] }
        func score(_ e: ExerciseDefinition) -> Int {
            var s = 0
            if current.pattern != "library", e.pattern == current.pattern { s += 4 }
            if e.muscleGroup == current.muscleGroup { s += 2 }
            if e.region == current.region { s += 1 }
            if e.loading == current.loading { s += 1 }
            return s
        }
        var scored: [(exercise: ExerciseDefinition, score: Int)] = []
        for candidate in exercises {
            guard candidate.id != id, candidate.pattern != "station", equipment.allows(candidate.requires) else { continue }
            let value = score(candidate)
            if value >= 2 { scored.append((candidate, value)) }
        }
        scored.sort { (a: (exercise: ExerciseDefinition, score: Int), b: (exercise: ExerciseDefinition, score: Int)) -> Bool in
            if a.score != b.score { return a.score > b.score }
            return a.exercise.name < b.exercise.name
        }
        return scored.prefix(limit).map { $0.exercise }
    }

    /// Session templates for a number of lifting days per week (capped at the largest split).
    public func split(liftingDays: Int) -> [StrengthSessionTemplate] {
        guard liftingDays > 0 else { return [] }
        let available = strength.splits.keys.compactMap(Int.init).sorted()
        let key = available.last(where: { $0 <= liftingDays }) ?? available.first ?? 1
        return (strength.splits[String(key)] ?? []).compactMap { strength.sessions[$0] }
    }

    /// Gym sessions for the week: the user's chosen split (its days in order, repeated if they
    /// lift more often than it has days), or the built-in split for that many sessions.
    public func liftTemplates(for profile: AthleteProfile, count: Int) -> [StrengthSessionTemplate] {
        guard count > 0 else { return [] }
        // Their own gym workouts: "Gym 1", "Gym 2"… placed by what the linked workouts work.
        if profile.style == .ownGym {
            return OwnWorkouts.gymTemplates(count: count, linked: profile.ownGymWorkouts ?? [:], exercises: exercises)
        }
        if let code = profile.splitCode, let days = programmes.strength?.split(code)?.days, !days.isEmpty {
            return (0..<count).map { days[$0 % days.count] }
        }
        return Array(split(liftingDays: count).prefix(count))
    }

    /// The exercise for a slot: a pattern chosen for the user's equipment, or the coach's
    /// named exercise (or the closest swap their equipment allows).
    public func exercise(for slot: ExerciseSlot, equipment: Equipment) -> ExerciseDefinition? {
        guard let name = slot.exerciseName else { return exercise(pattern: slot.pattern, equipment: equipment) }
        guard let named = exercises.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        if equipment.allows(named.requires) { return named }
        if let swap = exercise(pattern: named.pattern, equipment: equipment) { return swap }
        let muscle = named.muscleGroup
        return exercises.first { $0.id != named.id && $0.muscleGroup == muscle && equipment.allows($0.requires) }
    }

    public func prescription(for goal: TrainingGoal) -> GoalPrescription? {
        if let fromWorkbook = programmes.strength?.byGoal[goal.rawValue] { return fromWorkbook }
        let key: String
        switch goal {
        case .buildStrength: key = "buildStrength"
        case .buildMuscle: key = "buildMuscle"
        case .balancedHybrid, .hyrox: key = "balancedHybrid"
        case .first5k, .faster5k, .faster10k, .halfMarathon, .marathon: key = "running"
        }
        return strength.prescriptions[key]
    }

    /// Checks internal consistency: every slot resolves to an exercise for every
    /// equipment level, splits reference real sessions, and every goal has rules.
    public func validate() throws {
        for (name, session) in strength.sessions {
            for slot in session.slots {
                for equipment in Equipment.allCases where exercise(pattern: slot.pattern, equipment: equipment) == nil {
                    throw TemplateError.invalid("No \(slot.pattern) exercise for \(equipment.rawValue) (session \(name))")
                }
            }
        }
        for (key, names) in strength.splits {
            for name in names where strength.sessions[name] == nil {
                throw TemplateError.invalid("Split \(key) references unknown session \(name)")
            }
        }
        for goal in TrainingGoal.allCases {
            if rules.goals[goal.rawValue] == nil { throw TemplateError.invalid("No rules for goal \(goal.rawValue)") }
            if prescription(for: goal) == nil { throw TemplateError.invalid("No prescription for goal \(goal.rawValue)") }
            for level in ExperienceLevel.allCases where rules.peakVolumeMeters[goal.rawValue]?[level.rawValue] == nil {
                throw TemplateError.invalid("No peak volume for \(goal.rawValue)/\(level.rawValue)")
            }
        }
        for type in [RunSessionType.tempo, .intervals] {
            for level in ExperienceLevel.allCases where workouts(type: type, level: level).isEmpty {
                throw TemplateError.invalid("No \(type.rawValue) workouts for \(level.rawValue)")
            }
        }
    }
}

// MARK: - Workout bank

/// One of Kinetix's gym sessions, ready to start or save as your own.
public struct BankWorkout: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var focus: StrengthFocus
    public var items: [GymTemplateItem]
}

/// A split's sessions ("Push / Pull / Legs": Push, Pull, Legs).
public struct BankGroup: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// Who it suits, from the workbook.
    public var suits: String
    public var workouts: [BankWorkout]
}

extension TemplateLibrary {
    /// Every gym session in Kinetix's splits, with exercises for this equipment and sets/reps
    /// for this goal (the same choices the plan would make).
    public func workoutBank(equipment: Equipment, goal: TrainingGoal) -> [BankGroup] {
        let goalPrescription = prescription(for: goal)
            ?? GoalPrescription(main: SetScheme(sets: 3, repsLow: 6, repsHigh: 8, restSeconds: 120),
                                accessory: SetScheme(sets: 3, repsLow: 8, repsHigh: 12, restSeconds: 75))
        let splits = (programmes.strength?.splits ?? []).filter(\.shown)
        return splits.map { split in
            BankGroup(id: split.code, name: split.name, suits: split.suits, workouts: split.days.enumerated().map { index, day in
                BankWorkout(id: "\(split.code)-\(index)", name: day.name, focus: day.focus,
                            items: bankItems(day, equipment: equipment, prescription: goalPrescription))
            })
        }
    }

    func bankItems(_ session: StrengthSessionTemplate, equipment: Equipment, prescription: GoalPrescription) -> [GymTemplateItem] {
        var used = Set<String>()
        return session.slots.compactMap { slot in
            guard let exercise = exercise(for: slot, equipment: equipment), used.insert(exercise.id).inserted else { return nil }
            var scheme = slot.role == .main ? prescription.main : prescription.accessory
            if let sets = slot.sets { scheme.sets = sets }
            if let low = slot.repsLow { scheme.repsLow = low }
            if let high = slot.repsHigh { scheme.repsHigh = max(high, scheme.repsLow) }
            if let rest = slot.restSeconds { scheme.restSeconds = rest }
            let bodyweight = exercise.loading == .bodyweight
            if bodyweight, slot.repsLow == nil, slot.repsHigh == nil {
                scheme.repsLow = strength.bodyweightReps.repsLow
                scheme.repsHigh = strength.bodyweightReps.repsHigh
            }
            return GymTemplateItem(exerciseId: exercise.id, name: exercise.name, sets: scheme.sets, repsLow: scheme.repsLow,
                                   repsHigh: scheme.repsHigh, restSeconds: scheme.restSeconds, isBodyweight: bodyweight)
        }
    }
}
