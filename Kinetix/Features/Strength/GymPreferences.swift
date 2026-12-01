import Foundation
import Observation
import TrainingEngine

/// Your own gym details, kept on this iPhone: a note per exercise ("rope attachment, seat at
/// 4"), the weight steps your gym's kit goes up in, and any exercise-specific step.
@Observable
@MainActor
final class GymPreferences {
    static let shared = GymPreferences()

    private enum Keys {
        static let notes = "gym.exerciseNotes"
        static let steps = "gym.weightSteps"
        static let exerciseSteps = "gym.exerciseWeightSteps"
        static let variants = "gym.variantChoices"
    }

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var notes: [String: String]
    /// Gym-wide weight steps in kg, by kit: "dumbbell", "barbell", "machine".
    private(set) var steps: [String: Double]
    /// Steps for one exercise, overriding its kit's step.
    private(set) var exerciseSteps: [String: Double]
    /// The version they last did of each movement: variant group → exercise id.
    private(set) var variantChoices: [String: String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        notes = (defaults.dictionary(forKey: Keys.notes) as? [String: String]) ?? [:]
        steps = (defaults.dictionary(forKey: Keys.steps) as? [String: Double]) ?? [:]
        exerciseSteps = (defaults.dictionary(forKey: Keys.exerciseSteps) as? [String: Double]) ?? [:]
        variantChoices = (defaults.dictionary(forKey: Keys.variants) as? [String: String]) ?? [:]
    }

    // MARK: Equipment versions

    func rememberVariant(_ exercise: ExerciseDefinition) {
        guard let group = exercise.variant else { return }
        variantChoices[group] = exercise.id
        defaults.set(variantChoices, forKey: Keys.variants)
    }

    /// The version of this movement they did last time, when it's another one their equipment allows.
    func rememberedVariant(of exerciseId: String, equipment: Equipment, templates: TemplateLibrary) -> ExerciseDefinition? {
        guard let group = templates.exercise(id: exerciseId)?.variant, let chosen = variantChoices[group], chosen != exerciseId else { return nil }
        return templates.variants(of: exerciseId, equipment: equipment).first { $0.id == chosen }
    }

    func note(for exerciseId: String) -> String? {
        notes[exerciseId].flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    func setNote(_ text: String, for exerciseId: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { notes[exerciseId] = nil } else { notes[exerciseId] = String(trimmed.prefix(200)) }
        defaults.set(notes, forKey: Keys.notes)
    }

    func step(forKit kit: String) -> Double? { steps[kit] }

    func setStep(_ kg: Double?, forKit kit: String) {
        steps[kit] = kg.flatMap { $0 > 0 ? $0 : nil }
        defaults.set(steps, forKey: Keys.steps)
    }

    func step(forExercise exerciseId: String) -> Double? { exerciseSteps[exerciseId] }

    func setStep(_ kg: Double?, forExercise exerciseId: String) {
        exerciseSteps[exerciseId] = kg.flatMap { $0 > 0 ? $0 : nil }
        defaults.set(exerciseSteps, forKey: Keys.exerciseSteps)
    }

    // MARK: Weight steps

    /// The kits that have their own step in Settings.
    static let kits: [ExerciseLoading] = [.dumbbell, .barbell, .machine]

    /// Steps offered, in kg (metric) or lb (imperial).
    static func stepChoices(units: UnitSystem) -> [Double] {
        units == .metric ? [1, 1.25, 2, 2.5, 5] : [2.5, 5, 10]
    }

    /// The step when they haven't set one: 2 kg dumbbells, 2.5 kg plates and stacks (5 lb in lb).
    static func defaultStepKg(_ loading: ExerciseLoading, units: UnitSystem) -> Double {
        if units == .imperial { return Units.lbToKg(5) }
        return loading == .dumbbell ? 2 : 2.5
    }

    /// The step they've set for this exercise or its kit (nil = Kinetix's usual steps).
    func customStepKg(exerciseId: String, loading: ExerciseLoading?) -> Double? {
        if let own = exerciseSteps[exerciseId] { return own }
        guard let loading, loading != .bodyweight else { return nil }
        return steps[loading.rawValue]
    }

    /// The step the + and − buttons move by.
    func stepKg(exerciseId: String, loading: ExerciseLoading?, units: UnitSystem) -> Double {
        customStepKg(exerciseId: exerciseId, loading: loading) ?? Self.defaultStepKg(loading ?? .barbell, units: units)
    }
}
