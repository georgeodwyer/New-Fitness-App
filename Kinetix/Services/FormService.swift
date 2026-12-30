import Foundation
import SwiftData
import TrainingEngine

/// Keeps race predictions on current form: estimates fitness from the last six weeks of runs,
/// and once a week, when the prediction has moved, leaves a note saying so.
@MainActor
enum FormService {
    private static let vdotKey = "form.vdot"
    private static let sessionsKey = "form.sessions"
    private static let notedWeekKey = "form.notedWeek"
    private static let basisKey = "form.basis"
    /// When training paces last changed from current form: earlier runs' targets were set from
    /// the old paces, so only runs since then count.
    private static let pacesChangedKey = "form.pacesChangedAt"

    /// Fitness on current form (nil until there's enough recent training).
    static var formVDOT: Double? {
        let value = UserDefaults.standard.double(forKey: vdotKey)
        return value > 0 ? value : nil
    }
    static var formSessions: Int { UserDefaults.standard.integer(forKey: sessionsKey) }

    /// What the current estimate is based on, for "how this is worked out".
    struct Basis: Codable, Equatable {
        var signals: [FormEstimate.Signal]
        var consistencyEase: Double
        var volume: FormEstimate.Volume?
        var checkedAt: Date
    }

    static var basis: Basis? {
        UserDefaults.standard.data(forKey: basisKey).flatMap { try? JSONDecoder().decode(Basis.self, from: $0) }
    }

    /// Running in the last two weeks against the six weeks before (all runs, Strava ones too).
    static func volume(runs: [RunLogModel], now: Date) -> FormEstimate.Volume? {
        let day = 86_400.0
        let counted = runs.filter { $0.countsTowardsHistory && $0.startedAt <= now }
        let recent = counted.filter { $0.startedAt > now.addingTimeInterval(-14 * day) }
        let usual = counted.filter { $0.startedAt <= now.addingTimeInterval(-14 * day) && $0.startedAt > now.addingTimeInterval(-56 * day) }
        let usualKm = usual.reduce(0) { $0 + $1.distanceMeters } / 1000 / 6
        guard usualKm > 0 else { return nil }
        let recentKm = recent.reduce(0) { $0 + $1.distanceMeters } / 1000 / 2
        return FormEstimate.Volume(recentKmPerWeek: recentKm, usualKmPerWeek: usualKm)
    }

    /// The VDOT predictions use: current form when known, else the profile's race time.
    static func predictionVDOT(for profile: AthleteProfile) -> Double {
        formVDOT ?? PaceZones(profile: profile).vdot
    }

    /// Training paces are clearly behind current form: worth offering an update.
    static func shouldOfferPaceUpdate(for profile: AthleteProfile) -> Bool {
        guard let form = formVDOT else { return false }
        return form >= PaceZones(profile: profile).vdot * 1.02 && formSessions >= 2
    }

    static func check(profile: AthleteProfile, in context: ModelContext, now: Date = .now) {
        let changed = UserDefaults.standard.double(forKey: pacesChangedKey)
        let from = max(now.addingTimeInterval(-42 * 86_400), Date(timeIntervalSince1970: changed))
        let allRuns = (try? context.fetch(FetchDescriptor<RunLogModel>())) ?? []
        let runs = allRuns.filter { $0.countsTowardsHistory && !$0.isImportedFromStrava && $0.startedAt >= from }
        let evidence = runs.map { run in
            let work = run.segmentResults.filter { $0.segment.kind == .work && $0.durationSeconds >= 60 && $0.durationSeconds <= 600 }
            // Reps with a pace to hit (not run by effort, like hills), judged against that pace.
            let reps = work.compactMap { result -> FormEstimate.Rep? in
                guard let pace = result.averagePace, let range = result.segment.targetPace, result.segment.paceIsGuide != true else { return nil }
                return FormEstimate.Rep(pace: pace, target: Pace(secondsPerKm: (range.fastest.secondsPerKm + range.slowest.secondsPerKm) / 2))
            }
            return FormEstimate.Evidence(
                date: run.startedAt,
                bestEfforts: run.distanceMeters >= 1000 ? RunAnalysis.bestEfforts(route: run.route) : [:],
                intervalRepPaces: reps.isEmpty && run.runType == .intervals
                    ? work.filter { $0.durationSeconds <= 360 }.compactMap(\.averagePace) : [],
                reps: reps)
        }
        let base = PaceZones(profile: profile).vdot
        let previous = predictionVDOT(for: profile)
        let recentVolume = Self.volume(runs: allRuns, now: now)
        guard let result = FormEstimate.estimate(evidence, current: base, now: now, volume: recentVolume) else {
            // No fast efforts in the last six weeks: go back to the training paces rather than
            // keep an old estimate forever.
            UserDefaults.standard.removeObject(forKey: vdotKey)
            UserDefaults.standard.removeObject(forKey: sessionsKey)
            UserDefaults.standard.removeObject(forKey: basisKey)
            return
        }
        UserDefaults.standard.set(result.vdot, forKey: vdotKey)
        UserDefaults.standard.set(result.sessions, forKey: sessionsKey)
        let basis = Basis(signals: result.basis, consistencyEase: result.consistencyEase, volume: recentVolume, checkedAt: now)
        if let data = try? JSONEncoder().encode(basis) { UserDefaults.standard.set(data, forKey: basisKey) }

        // At most one note a week, and only when the goal prediction moved by 5 s or more.
        let calendar = Calendar.kinetix
        let week = Int(calendar.startOfISOWeek(for: now).timeIntervalSince1970)
        guard UserDefaults.standard.integer(forKey: notedWeekKey) != week else { return }
        let meters = goalMeters(profile.goal)
        let before = PaceZones(vdot: previous).predictedTime(distanceMeters: meters)
        let after = PaceZones(vdot: result.vdot).predictedTime(distanceMeters: meters)
        let change = Int((before - after).rounded())
        guard abs(change) >= 5 else { return }
        UserDefaults.standard.set(week, forKey: notedWeekKey)
        let name = distanceName(meters)
        let summary = change > 0
            ? "Your \(name) prediction improved \(Units.formatMinutesSeconds(Double(change))) (now \(Units.formatMinutesSeconds(after))), from your recent training."
            : result.consistencyEase > 0
                ? "Your \(name) prediction eased \(Units.formatMinutesSeconds(Double(-change))) (now \(Units.formatMinutesSeconds(after))), as you've run less than usual lately. A couple of normal weeks puts it back."
                : "Your \(name) prediction slipped \(Units.formatMinutesSeconds(Double(-change))) (now \(Units.formatMinutesSeconds(after))). Recent runs were a bit slower; a good week puts it back."
        context.insert(PlanChangeModel(summary: summary, now: now))
        try? context.save()
    }

    /// Sets training paces from current form (the runner confirmed it) and rebuilds the plan's paces.
    static func applyForm(to model: UserProfileModel, in context: ModelContext) {
        guard let form = formVDOT else { return }
        var profile = model.profile
        let seconds = PaceZones(vdot: form).predictedTime(distanceMeters: 10000)
        profile.recentRace = RaceResult(distanceMeters: 10000, timeSeconds: seconds.rounded())
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: pacesChangedKey)
        model.profile = profile
        model.touch()
        PlanService.rebuildRemainder(for: profile, in: context, keepOutline: true)
    }

    static func goalMeters(_ goal: TrainingGoal) -> Double {
        switch goal {
        case .first5k, .faster5k: return 5000
        case .halfMarathon: return 21097.5
        case .marathon: return 42195
        default: return 10000
        }
    }

    static func distanceName(_ meters: Double) -> String {
        switch meters {
        case 5000: return "5K"
        case 21097.5: return "half marathon"
        case 42195: return "marathon"
        default: return "10K"
        }
    }
}
