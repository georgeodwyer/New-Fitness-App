import Foundation
import SwiftData
import TrainingEngine

/// Runs the strength side of the app: starting/resuming a workout, and on finish
/// applying double progression, recording PRs, and updating future sessions.
@MainActor
enum StrengthService {
    struct ExerciseChange: Identifiable {
        let id = UUID()
        let exerciseName: String
        let change: ProgressionDecision.Change
        let reason: String
    }

    struct RecordAchieved: Identifiable {
        let id = UUID()
        let exerciseName: String
        let record: PersonalRecord
    }

    struct Summary {
        var title: String
        var durationSeconds: Double
        var volumeKg: Double
        var completedSets: Int
        var effort: Double
        var load: Double
        var changes: [ExerciseChange]
        var records: [RecordAchieved]
    }

    /// Returns the in-progress log for this session, or creates one pre-filled with targets.
    static func startOrResume(_ session: PlannedSessionModel, in context: ModelContext, now: Date = .now) -> StrengthLogModel {
        let sessionID: UUID? = session.id
        let descriptor = FetchDescriptor<StrengthLogModel>(predicate: #Predicate { $0.plannedSessionId == sessionID && !$0.isFinished })
        if let existing = try? context.fetch(descriptor).first(where: { !$0.isSoftDeleted }) {
            return existing
        }

        let log = StrengthLogModel(plannedSessionId: session.id, startedAt: now)
        log.title = session.title
        context.insert(log)
        let weights = PlanService.workingWeights(in: context)
        let prescription = session.strengthPrescription?.exercises ?? []
        // Their own gym workout linked to a "Gym n" day: carry on exactly from last time (sets,
        // reps and weights), like starting it from the Workout tab.
        let isOwnWorkout = session.gymSlotNumber != nil
        let templates = PlanService.templates
        let rules = templates.strength.progressionRules
        for (order, exercise) in prescription.enumerated() {
            let heavy = exercise.isHeavy == true
            // Use the latest working weight (progression may have moved on since the plan was generated).
            // A heavy week's main lift keeps its heavier weight (kept up to date with the working weight).
            let planned = exercise.weightKg.map { heavy ? $0 : (weights[exercise.progressionKey] ?? $0) } ?? 0
            let definition = templates.exercise(id: exercise.exerciseId)
            // A light lift whose next step is a big jump aims past the top of the range.
            let ceiling = definition.map { rules.repsForIncrease(repRange: exercise.repRange, loading: $0.loading, region: $0.region,
                                                                 weightKg: planned) }
            let previous = GymService.previousSets(exerciseId: exercise.exerciseId, excluding: log, in: context)
            let isBodyweight = exercise.weightKg == nil
            let setCount = isOwnWorkout && !previous.isEmpty ? previous.count : exercise.sets
            for index in 0..<setCount {
                let last = previous.isEmpty ? nil : previous[min(index, previous.count - 1)]
                let weight: Double
                let reps: Int
                if isOwnWorkout, let last {
                    weight = isBodyweight ? 0 : last.weightKg
                    reps = last.reps
                } else {
                    // No working weight yet (never done in a plan session): start from last time.
                    weight = planned > 0 || isBodyweight ? planned : (last?.weightKg ?? 0)
                    // Reps climb one at a time from last time (not straight to the top of the range).
                    reps = heavy ? exercise.repRange.lower
                        : RepTarget.reps(setIndex: index, range: exercise.repRange, weightKg: weight, previous: previous, ceiling: ceiling)
                }
                let set = SetLogModel(exerciseId: exercise.exerciseId, setIndex: index, targetReps: reps, targetWeightKg: weight, now: now)
                // The sets fill in with what they did last time; the suggestion (from progression)
                // shows above them.
                if heavy {
                    // A heavy week: the sets fill in with the heavier weight and its reps, not last time's.
                    set.actualReps = reps
                    set.actualWeightKg = weight
                } else if let last {
                    set.actualReps = last.reps
                    set.actualWeightKg = isBodyweight ? 0 : last.weightKg
                }
                set.progressionKey = exercise.progressionKey
                set.exerciseName = exercise.name
                set.exerciseOrder = order
                set.repRangeLower = exercise.repRange.lower
                set.repRangeUpper = exercise.repRange.upper
                set.restSeconds = exercise.restSeconds
                set.isBodyweight = isBodyweight
                set.isHeavy = heavy
                context.insert(set)
                set.session = log
            }
        }
        // The version of each movement they did last time (heavy-week main lifts stay as planned).
        let equipment = GymService.profileEquipment(in: context)
        for exercise in prescription where exercise.isHeavy != true {
            if let other = GymPreferences.shared.rememberedVariant(of: exercise.exerciseId, equipment: equipment, templates: templates) {
                WorkoutEditService.swap(key: exercise.progressionKey, to: other, in: log, context: context)
            }
        }
        try? context.save()
        return log
    }

    /// A planned gym session done without tracking it in Kinetix. "All sets as planned" ticks
    /// every set at its target (so weights progress as usual); otherwise nothing is ticked and
    /// weights hold. Never sent to Health or Strava.
    @discardableResult
    static func logManual(for session: PlannedSessionModel, allSetsDone: Bool, startedAt: Date, durationSeconds: Double,
                          effort: Double, units: UnitSystem, in context: ModelContext) -> Summary {
        let log = startOrResume(session, in: context, now: startedAt)
        log.startedAt = startedAt
        log.isManual = true
        let finishedAt = startedAt.addingTimeInterval(max(durationSeconds, 60))
        for set in log.orderedSets {
            if allSetsDone {
                set.actualReps = set.targetReps
                set.actualWeightKg = set.targetWeightKg
                set.completedAt = finishedAt
            } else {
                set.completedAt = nil
            }
            set.touch(now: finishedAt)
        }
        return finish(log, planned: session, effort: effort, units: units, in: context, now: finishedAt)
    }

    /// Adds one more set to an exercise, copying the previous set's targets.
    static func addSet(after last: SetLogModel, to log: StrengthLogModel, in context: ModelContext) {
        let set = SetLogModel(exerciseId: last.exerciseId, setIndex: last.setIndex + 1, targetReps: last.targetReps, targetWeightKg: last.actualWeightKg)
        set.progressionKey = last.progressionKey
        set.exerciseName = last.exerciseName
        set.exerciseOrder = last.exerciseOrder
        set.repRangeLower = last.repRangeLower
        set.repRangeUpper = last.repRangeUpper
        set.restSeconds = last.restSeconds
        set.isBodyweight = last.isBodyweight
        context.insert(set)
        set.session = log
        log.touch()
    }

    /// Takes a set out of the workout; the exercise's later sets move up one.
    static func removeSet(_ set: SetLogModel, from log: StrengthLogModel, in context: ModelContext) {
        if set.isCompleted, let seconds = set.activeSeconds {
            log.activeSeconds = max(0, log.activeSeconds - seconds)
        }
        set.softDelete()
        for later in log.orderedSets where later.progressionKey == set.progressionKey && later.setIndex > set.setIndex {
            later.setIndex -= 1
            later.touch()
        }
        log.touch()
        try? context.save()
    }

    /// Completes the workout: progression, records, load, and plan updates.
    static func finish(
        _ log: StrengthLogModel,
        planned: PlannedSessionModel?,
        effort: Double,
        units: UnitSystem,
        in context: ModelContext,
        now: Date = .now
    ) -> Summary {
        let templates = PlanService.templates
        let rules = templates.strength.progressionRules
        let sets = log.orderedSets
        let groups = Dictionary(grouping: sets, by: \.progressionKey)
        let orderedKeys = groups.keys.sorted { (groups[$0]?.first?.exerciseOrder ?? 0) < (groups[$1]?.first?.exerciseOrder ?? 0) }

        var changes: [ExerciseChange] = []
        var records: [RecordAchieved] = []
        var newWeights: [String: Double] = [:]
        // Missed reps on a low-recovery day (below 67) still hold the weight, but don't count towards a reset.
        let lowRecovery = (BalanceService.todaysRecovery(in: context, now: log.startedAt)?.score ?? 100) < 67
        // A sore area (legs or upper body 1–2 out of 5 on the check-in) is treated the same for its exercises.
        let soreRegions = (BalanceService.todaysCheckIn(in: context, now: log.startedAt).map(Rebalancer.soreAreas) ?? [])
            .reduce(into: Set<BodyRegion>()) { $0.formUnion($1 == .legs ? [.lower] : [.upper]) }

        for key in orderedKeys {
            guard let exerciseSets = groups[key], let first = exerciseSets.first else { continue }
            let results = exerciseSets.map {
                SetResult(weightKg: $0.isBodyweight ? nil : $0.actualWeightKg, reps: $0.actualReps, rpe: $0.rpe, completed: $0.isCompleted)
            }
            let definition = templates.exercise(id: first.exerciseId)
            let range = RepRange(first.repRangeLower, first.repRangeUpper)

            // A heavy week's main lift is a one-off: the working weight stays as it is.
            if exerciseSets.contains(where: \.isHeavy) {
                if results.contains(where: \.completed) {
                    changes.append(ExerciseChange(exerciseName: first.exerciseName, change: .none,
                                                  reason: "\(first.exerciseName): heavy week, so your working weight stays as it is. Back to it next week."))
                }
            } else if !log.isRecorded {
            // Progression (plan sessions only; your own workouts pre-fill from last time instead).
                let stateModel = exerciseState(for: key, first: first, in: context)
                var state = ProgressionState(workingWeightKg: stateModel?.workingWeightKg ?? first.targetWeightKg,
                                             stallCount: stateModel?.stallCount ?? 0)
                // They lifted a different weight from the plan (e.g. 78.5 kg against 55): carry on
                // from what they actually did, then progress from there as usual.
                var adopted = false
                if state.workingWeightKg > 0, !first.isBodyweight, let used = Self.mostUsedWeight(exerciseSets),
                   abs(used - state.workingWeightKg) >= StrengthMath.increment(for: definition?.loading ?? .barbell) {
                    state = ProgressionState(workingWeightKg: used, stallCount: 0)
                    adopted = true
                }
                if state.workingWeightKg <= 0, !first.isBodyweight {
                    // First time on a machine with no default: what they lifted becomes the working weight.
                    if let used = exerciseSets.filter({ $0.isCompleted && $0.actualWeightKg > 0 }).map(\.actualWeightKg).max(), let stateModel {
                        stateModel.workingWeightKg = used
                        stateModel.stallCount = 0
                        stateModel.lastChangeReason = "Set from your first session"
                        stateModel.lastChangedAt = now
                        stateModel.touch(now: now)
                        newWeights[key] = used
                    }
                } else {
                    let decision = Progression.evaluate(
                        exerciseName: first.exerciseName,
                        loading: definition?.loading ?? (first.isBodyweight ? .bodyweight : .barbell),
                        region: definition?.region ?? .upper,
                        repRange: range,
                        prescribedSets: exerciseSets.count,
                        state: state,
                        sets: results,
                        rules: rules.withStep(GymPreferences.shared.customStepKg(exerciseId: first.exerciseId, loading: definition?.loading)),
                        units: units,
                        countsMisses: !lowRecovery && !soreRegions.contains(definition?.region ?? .upper)
                    )
                    if decision.change != .none, let stateModel {
                        stateModel.workingWeightKg = decision.newState.workingWeightKg
                        stateModel.stallCount = decision.newState.stallCount
                        stateModel.lastChangeReason = decision.reason
                        stateModel.lastChangedAt = now
                        stateModel.touch(now: now)
                        newWeights[key] = decision.newState.workingWeightKg
                    } else if adopted, let stateModel {
                        stateModel.workingWeightKg = state.workingWeightKg
                        stateModel.stallCount = 0
                        stateModel.lastChangeReason = "Carrying on from the weight you lifted"
                        stateModel.lastChangedAt = now
                        stateModel.touch(now: now)
                        newWeights[key] = state.workingWeightKg
                    }
                    if results.contains(where: \.completed) {
                        changes.append(ExerciseChange(exerciseName: first.exerciseName, change: decision.change, reason: decision.reason))
                    }
                }
            }

            // Personal records (per exercise, across roles).
            let previous = storedBests(for: first.exerciseId, in: context)
            let beaten = PersonalRecords.newRecords(sets: results, previousBests: previous.mapValues(\.value))
            records += beaten.map { RecordAchieved(exerciseName: first.exerciseName, record: $0) }
            for (kind, value) in PersonalRecords.bests(in: results) {
                if let existing = previous[kind] {
                    if value > existing.value {
                        existing.value = value
                        existing.achievedAt = now
                        existing.touch(now: now)
                    }
                } else {
                    context.insert(PersonalRecordModel(recordKey: first.exerciseId, kindRaw: kind.rawValue, value: value, achievedAt: now))
                }
            }
        }

        // Session totals and load (sRPE = minutes × effort).
        let duration = min(now.timeIntervalSince(log.startedAt), 4 * 3600)
        let completed = sets.filter(\.isCompleted)
        log.durationSeconds = duration
        log.effort = effort
        log.load = SessionLoad.srpe(durationSeconds: duration, effort: effort)
        log.isFinished = true
        log.finishedAt = now
        log.touch(now: now)

        if let planned {
            planned.status = .completed
        }
        applyNewWeights(newWeights, in: context, now: now)
        try? context.save()
        SyncService.shared.requestSync()
        ActivityExportService.strengthFinished(log, units: units, in: context)

        let summary = Summary(
            title: log.title,
            durationSeconds: duration,
            volumeKg: log.volumeKg,
            completedSets: completed.count,
            effort: effort,
            load: log.load,
            changes: changes,
            records: records
        )
        // The result (shows when Kinetix isn't on screen) and the week's notifications brought up to date.
        ActivityNotifications.afterGymSaved(log.id, summary: summary, in: context)
        return summary
    }

    /// Abandons an in-progress workout (its sets are removed).
    static func discard(_ log: StrengthLogModel, in context: ModelContext) {
        context.delete(log)
        try? context.save()
    }

    // MARK: - Helpers

    /// The weight used on most of the finished sets (the heavier one on a tie).
    static func mostUsedWeight(_ sets: [SetLogModel]) -> Double? {
        let weights = sets.filter { $0.isCompleted && $0.actualWeightKg > 0 }.map(\.actualWeightKg)
        guard !weights.isEmpty else { return nil }
        let counts = Dictionary(weights.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { a, b in a.value != b.value ? a.value < b.value : a.key < b.key }?.key
    }

    private static func exerciseState(for key: String, first: SetLogModel, in context: ModelContext) -> ExerciseStateModel? {
        let descriptor = FetchDescriptor<ExerciseStateModel>(predicate: #Predicate { $0.progressionKey == key })
        if let existing = try? context.fetch(descriptor).first { return existing }
        guard !first.isBodyweight else { return nil }
        let state = ExerciseStateModel(progressionKey: key, exerciseId: first.exerciseId, workingWeightKg: first.targetWeightKg,
                                       repRangeLower: first.repRangeLower, repRangeUpper: first.repRangeUpper)
        state.exerciseName = first.exerciseName
        context.insert(state)
        return state
    }

    private static func storedBests(for exerciseId: String, in context: ModelContext) -> [RecordKind: PersonalRecordModel] {
        let descriptor = FetchDescriptor<PersonalRecordModel>(predicate: #Predicate { $0.recordKey == exerciseId })
        let models = (try? context.fetch(descriptor)) ?? []
        var result: [RecordKind: PersonalRecordModel] = [:]
        for model in models where !model.isSoftDeleted {
            if let kind = RecordKind(rawValue: model.kindRaw) { result[kind] = model }
        }
        return result
    }

    /// Updates the weights in already-generated future sessions.
    private static func applyNewWeights(_ weights: [String: Double], in context: ModelContext, now: Date) {
        guard !weights.isEmpty else { return }
        let planned = SessionStatus.planned.rawValue
        let today = Calendar.kinetix.startOfDay(for: now)
        let descriptor = FetchDescriptor<PlannedSessionModel>(predicate: #Predicate { $0.statusRaw == planned && $0.date >= today })
        for session in (try? context.fetch(descriptor)) ?? [] {
            guard var prescription = session.strengthPrescription else { continue }
            var changed = false
            for index in prescription.exercises.indices {
                let key = prescription.exercises[index].progressionKey
                if let weight = weights[key], prescription.exercises[index].weightKg != nil {
                    if prescription.exercises[index].isHeavy == true {
                        // A heavy week stays about 5% over the working weight.
                        let loading = PlanService.templates.exercise(id: prescription.exercises[index].exerciseId)?.loading ?? .barbell
                        prescription.exercises[index].weightKg = StrengthMath.heavyWeight(working: weight, loading: loading)
                    } else {
                        prescription.exercises[index].weightKg = weight
                    }
                    changed = true
                }
            }
            if changed {
                session.strengthPrescriptionData = StoredJSON.encode(prescription)
                session.touch(now: now)
            }
        }
    }

    /// Renames a finished session and/or changes its effort (which changes its load).
    static func update(_ log: StrengthLogModel, title: String, effort: Double, in context: ModelContext) {
        log.title = title.trimmingCharacters(in: .whitespaces).isEmpty ? log.title : title
        log.effort = effort
        log.load = SessionLoad.srpe(durationSeconds: log.durationSeconds, effort: effort)
        log.touch()
        try? context.save()
        SyncService.shared.requestSync()
    }

    /// Removes a finished session (and its sets) from Kinetix and the training load. A planned
    /// session it completed is reopened. Working weights and records already set are kept.
    static func delete(_ log: StrengthLogModel, in context: ModelContext) {
        PlanService.reopen(sessionId: log.plannedSessionId, in: context)
        for set in log.sets { set.softDelete() }
        log.softDelete()
        try? context.save()
        SyncService.shared.requestSync()
    }
}
