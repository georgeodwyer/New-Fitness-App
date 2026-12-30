import Foundation
import SwiftData
import TrainingEngine

/// Saves runs: a checkpoint every so often while running (so a crash doesn't lose
/// the run), and the final record with effort and load.
@MainActor
enum RunService {
    /// Splits with no heart rate (the readings reached Apple Health after the run ended, as an
    /// Apple Watch's often do when the iPhone records): fills them from Health's readings for
    /// the run's time, and adds any readings missing from the end of the heart-rate chart.
    static func backfillHeartRate(_ log: RunLogModel, in context: ModelContext) async {
        let splits = log.splits
        guard !splits.isEmpty, splits.contains(where: { $0.averageHeartRate == nil }), !log.isImportedFromStrava else { return }
        let end = log.finishedAt ?? log.startedAt.addingTimeInterval(log.durationSeconds)
        let readings = await HealthService.shared.heartRates(from: log.startedAt, to: end.addingTimeInterval(30))
        guard !readings.isEmpty else { return }
        // Time into the run (exact without pauses; close enough with them).
        let start = log.startedAt
        let latest: Double = log.durationSeconds + 30
        var health: [HeartRateSample] = []
        for reading in readings {
            let elapsed: Double = reading.date.timeIntervalSince(start)
            guard elapsed >= 0, elapsed <= latest, reading.bpm > 30, reading.bpm < 250 else { continue }
            health.append(HeartRateSample(elapsed: elapsed, bpm: reading.bpm))
        }
        let filled = Split.fillingHeartRates(splits, samples: health)
        guard filled != splits else { return }
        log.splitsData = StoredJSON.encode(filled)
        var samples = log.heartRateSamples
        let lastRecorded = samples.last?.elapsed ?? -1
        samples += health.filter { $0.elapsed > lastRecorded + 5 }
        log.heartRateData = StoredJSON.encode(samples)
        log.maxHeartRate = max(log.maxHeartRate ?? 0, samples.map(\.bpm).max() ?? 0)
        log.touch()
        try? context.save()
    }

    static func begin(planned: PlannedSessionModel?, title: String, simulated: Bool, recordType: RecordRunType? = nil,
                      treadmill: Bool = false, in context: ModelContext, now: Date = .now) -> RunLogModel {
        let log = RunLogModel(plannedSessionId: planned?.id, startedAt: now)
        log.title = title
        log.usedSimulatedGPS = simulated
        log.isTreadmill = treadmill
        log.recordTypeRaw = recordType?.rawValue
        if let type = recordType?.sessionType {
            log.runTypeRaw = type.rawValue
        } else if case .run(let type)? = planned?.kind {
            log.runTypeRaw = type.rawValue
        }
        context.insert(log)
        try? context.save()
        return log
    }

    /// Copies the engine's summary into the log.
    static func record(_ summary: RunSummary, into log: RunLogModel, now: Date = .now) {
        log.durationSeconds = summary.durationSeconds
        log.distanceMeters = summary.distanceMeters
        log.routeData = StoredJSON.encode(summary.route)
        log.splitsData = StoredJSON.encode(summary.splits)
        log.segmentsData = StoredJSON.encode(summary.segments)
        log.lapsData = summary.laps.flatMap { $0.isEmpty ? nil : StoredJSON.encode($0) }
        log.averageHeartRate = summary.averageHeartRate
        log.maxHeartRate = summary.maxHeartRate
        log.heartRateData = summary.heartRateSamples.isEmpty ? nil : StoredJSON.encode(summary.heartRateSamples)
        log.stepsData = summary.stepSamples.flatMap { $0.isEmpty ? nil : StoredJSON.encode($0) }
        log.timeInTargetSeconds = summary.timeInTargetSeconds
        log.targetedSeconds = summary.targetedSeconds
        log.touch(now: now)
    }

    static func checkpoint(_ summary: RunSummary, into log: RunLogModel, in context: ModelContext) {
        record(summary, into: log)
        try? context.save()
    }

    static func finish(_ summary: RunSummary, log: RunLogModel, planned: PlannedSessionModel?, effort: Double, in context: ModelContext, now: Date = .now) {
        record(summary, into: log, now: now)
        log.effort = effort
        log.load = SessionLoad.srpe(durationSeconds: summary.durationSeconds, effort: effort)
        log.isFinished = true
        log.finishedAt = now
        planned?.status = .completed
        try? context.save()
        SyncService.shared.requestSync()
        ActivityExportService.runFinished(log, in: context)
        // The result (shows when Kinetix isn't on screen, e.g. a run finished on the watch), and
        // the week's notifications brought up to date.
        ActivityNotifications.afterRunSaved(log.id, in: context)
    }

    /// A run that was recording when Kinetix stopped (closed by iOS, out of battery or a crash):
    /// unfinished, at least a minute long, and not checkpointed in the last two minutes.
    static func interrupted(in context: ModelContext, excluding activeLogId: UUID? = nil, now: Date = .now) -> RunLogModel? {
        let descriptor = FetchDescriptor<RunLogModel>(predicate: #Predicate { !$0.isFinished && $0.deletedAt == nil })
        return ((try? context.fetch(descriptor)) ?? [])
            .filter { $0.id != activeLogId && $0.durationSeconds >= 60 && now.timeIntervalSince($0.updatedAt) > 120 }
            .max { $0.startedAt < $1.startedAt }
    }

    /// Saves an interrupted run as it was at its last checkpoint, with the session's usual
    /// effort (it can be changed afterwards on the run).
    static func saveInterrupted(_ log: RunLogModel, in context: ModelContext) {
        let plannedId = log.plannedSessionId
        let planned = plannedId.flatMap { id in
            try? context.fetch(FetchDescriptor<PlannedSessionModel>(predicate: #Predicate { $0.id == id })).first
        }
        let effort = planned?.plannedEffort ?? log.recordType?.typicalEffort ?? 5
        log.effort = effort
        log.load = SessionLoad.srpe(durationSeconds: log.durationSeconds, effort: effort)
        log.isFinished = true
        log.finishedAt = log.startedAt.addingTimeInterval(log.durationSeconds)
        log.touch()
        planned?.status = .completed
        try? context.save()
        SyncService.shared.requestSync()
        ActivityExportService.runFinished(log, in: context)
        // The result (shows when Kinetix isn't on screen, e.g. a run finished on the watch), and
        // the week's notifications brought up to date.
        ActivityNotifications.afterRunSaved(log.id, in: context)
    }

    /// A planned run done without recording it in Kinetix (forgot the app, a treadmill…):
    /// saved with what they enter, counted for load and the plan, never sent to Health or
    /// Strava (it may well be there already).
    @discardableResult
    static func logManual(for planned: PlannedSessionModel, startedAt: Date, durationSeconds: Double, distanceMeters: Double,
                          effort: Double, averageHeartRate: Double? = nil, source: String = RunLogModel.manualSource,
                          in context: ModelContext, now: Date = .now) -> RunLogModel {
        let log = RunLogModel(plannedSessionId: planned.id, startedAt: startedAt, now: now)
        log.title = planned.title
        if case .run(let type) = planned.kind { log.runTypeRaw = type.rawValue }
        log.importSourceRaw = source
        log.durationSeconds = max(durationSeconds, 0)
        log.distanceMeters = max(distanceMeters, 0)
        log.averageHeartRate = averageHeartRate
        log.effort = effort
        log.load = SessionLoad.srpe(durationSeconds: log.durationSeconds, effort: effort)
        log.isFinished = true
        log.finishedAt = startedAt.addingTimeInterval(log.durationSeconds)
        context.insert(log)
        planned.status = .completed
        planned.touch(now: now)
        try? context.save()
        SyncService.shared.requestSync()
        return log
    }

    static func discard(_ log: RunLogModel, in context: ModelContext) {
        context.delete(log)
        try? context.save()
    }
}

extension RunService {
    /// Renames a finished run and/or changes its effort (which changes its training load).
    static func update(_ log: RunLogModel, title: String, effort: Double, in context: ModelContext) {
        log.title = title.trimmingCharacters(in: .whitespaces).isEmpty ? log.title : title
        log.effort = effort
        log.load = SessionLoad.srpe(durationSeconds: log.durationSeconds, effort: effort)
        log.touch()
        try? context.save()
        SyncService.shared.requestSync()
    }

    /// Removes a run from Kinetix (and its training load). A planned session it completed
    /// goes back to planned. Copies already in Apple Health or on Strava are left alone.
    static func delete(_ log: RunLogModel, in context: ModelContext) {
        PlanService.reopen(sessionId: log.plannedSessionId, in: context)
        log.softDelete()
        try? context.save()
        SyncService.shared.requestSync()
    }
}

extension RunLogModel {
    var heartRateSamples: [HeartRateSample] { StoredJSON.decode([HeartRateSample].self, from: heartRateData) ?? [] }
    var stepSamples: [StepSample]? { StoredJSON.decode([StepSample].self, from: stepsData) }
    var runType: RunSessionType? { runTypeRaw.flatMap(RunSessionType.init(rawValue:)) }
    var recordType: RecordRunType? { recordTypeRaw.flatMap(RecordRunType.init(rawValue:)) }
    /// "Recorded" for Record-tab runs, "Planned" for plan sessions.
    var sourceTag: String? {
        if isImportedFromStrava { return "From Strava" }
        if isFromGarmin { return "Garmin" }
        if isLoggedByHand { return "Logged by hand" }
        if isFromHealth { return "From Apple Health" }
        if recordTypeRaw != nil { return "Recorded" }
        return plannedSessionId != nil ? "Planned" : nil
    }
    /// Recorded elsewhere and brought in from Strava (never sent back to Strava or Health).
    var isImportedFromStrava: Bool { importSourceRaw == "strava" }
    /// Recorded on the Kinetix Garmin app: Garmin Connect already has it (and sends it on to
    /// Strava and Health if you've linked them), so Kinetix doesn't upload it again.
    var isFromGarmin: Bool { importSourceRaw == "garmin" }
    static let manualSource = "manual"
    /// A run recorded in another app (e.g. Apple's Workout app on a GymKit treadmill) that the
    /// runner counted as a planned run: already in Health, so never sent there or to Strava.
    static let healthSource = "health"
    var isFromHealth: Bool { importSourceRaw == Self.healthSource }
    /// Marked as done by hand (not recorded in Kinetix): no route, never exported.
    var isLoggedByHand: Bool { importSourceRaw == Self.manualSource }
    /// Simulated GPS runs are practice data: shown, but left out of totals and best efforts.
    var countsTowardsHistory: Bool { isFinished && !isSoftDeleted && !usedSimulatedGPS }
    var route: [RoutePoint] { StoredJSON.decode([RoutePoint].self, from: routeData) ?? [] }
    var splits: [Split] { StoredJSON.decode([Split].self, from: splitsData) ?? [] }
    var laps: [Lap] { StoredJSON.decode([Lap].self, from: lapsData) ?? [] }
    var segmentResults: [SegmentResult] { StoredJSON.decode([SegmentResult].self, from: segmentsData) ?? [] }
    var averagePace: Pace? { distanceMeters > 50 && durationSeconds > 0 ? Pace(metersPerSecond: distanceMeters / durationSeconds) : nil }
}
