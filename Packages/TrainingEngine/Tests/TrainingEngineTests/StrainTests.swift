import XCTest
@testable import TrainingEngine

final class StrainTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let now = Date(timeIntervalSince1970: 1_760_000_000) // a fixed morning (08:53 UTC)

    func testZonesFromAge() {
        let zones = HeartRateZones.make(age: 40, recordedMax: nil)
        XCTAssertEqual(zones.maxHeartRate, 180)
        XCTAssertEqual(zones.maxSource, .age)
        XCTAssertEqual(zones.starts, [90, 108, 126, 144, 162])
        XCTAssertEqual(zones.zone(for: 80), 0)
        XCTAssertEqual(zones.zone(for: 130), 3)
        XCTAssertEqual(zones.zone(for: 175), 5)
        XCTAssertEqual(zones.range(of: 2), 108...125)
    }

    func testRecordedMaxRaisesZonesButIgnoresOneSpike() {
        XCTAssertEqual(HeartRateZones.recordedMax([186, 240, 179, 188]), 186)
        XCTAssertNil(HeartRateZones.recordedMax([200]))
        let zones = HeartRateZones.make(age: 40, recordedMax: 186)
        XCTAssertEqual(zones.maxHeartRate, 186)
        XCTAssertEqual(zones.maxSource, .recorded)
        // A lower recorded max doesn't pull the age estimate down.
        XCTAssertEqual(HeartRateZones.make(age: 40, recordedMax: 170).maxHeartRate, 180)
    }

    func testCustomZones() {
        let settings = HeartRateZoneSettings(maxHeartRate: 195, zoneStarts: [100, 120, 140, 160, 175])
        let zones = HeartRateZones.make(age: 40, recordedMax: 186, settings: settings)
        XCTAssertTrue(zones.isCustom)
        XCTAssertEqual(zones.maxSource, .custom)
        XCTAssertEqual(zones.maxHeartRate, 195)
        XCTAssertEqual(zones.zone(for: 150), 3)
        // Out-of-order starts fall back to the automatic zones.
        let bad = HeartRateZones.make(age: 40, recordedMax: nil, settings: HeartRateZoneSettings(zoneStarts: [100, 90, 140, 160, 175]))
        XCTAssertFalse(bad.isCustom)
    }

    func testStrainScale() {
        XCTAssertEqual(Strain.strain(load: 0), 0)
        XCTAssertEqual(Strain.strain(load: 1000), 100, accuracy: 0.001)
        XCTAssertEqual(Strain.strain(load: 5000), 100)
        // An easy hour (zone 2) lands around 10, a hard hour around 13.
        XCTAssertEqual(Strain.strain(load: 120), 45.7, accuracy: 1.5)
        XCTAssertEqual(Strain.strain(load: 240), 61.9, accuracy: 1.5)
        XCTAssertEqual(Strain.load(forStrain: Strain.strain(load: 300)), 300, accuracy: 0.01)
    }

    func testHeartRateAndEffortAgree() {
        let zones = HeartRateZones.make(age: 40, recordedMax: nil)
        // An hour at 115 bpm (zone 2), a sample every 5 s.
        let samples = stride(from: 0.0, through: 3600, by: 5).map { HeartRateSample(elapsed: $0, bpm: 115) }
        XCTAssertEqual(Strain.load(samples: samples, zones: zones), 120, accuracy: 0.5)
        XCTAssertEqual(Strain.load(averageHeartRate: 115, durationSeconds: 3600, zones: zones), 120)
        // The same hour logged as effort 4 without heart rate.
        XCTAssertEqual(Strain.load(durationSeconds: 3600, effort: 4), 120)
        // A gap (watch lost contact) counts as 15 s, not the whole gap.
        let gappy = [HeartRateSample(elapsed: 0, bpm: 115), HeartRateSample(elapsed: 600, bpm: 115), HeartRateSample(elapsed: 605, bpm: 115)]
        XCTAssertEqual(Strain.load(samples: gappy, zones: zones), (15.0 + 5) / 60 * 2, accuracy: 0.001)
        let minutes = Strain.minutesInZones(samples: samples, zones: zones)
        XCTAssertEqual(minutes[2], 60, accuracy: 0.1)
    }

    func testRecoveryScalesTheDay() {
        XCTAssertEqual(RecoveryScore.volumeMultiplier(score: 95), 1.05)
        XCTAssertEqual(RecoveryScore.volumeMultiplier(score: 72), 1)
        XCTAssertEqual(RecoveryScore.volumeMultiplier(score: 67), 1)
        XCTAssertEqual(RecoveryScore.volumeMultiplier(score: 50), 0.847, accuracy: 0.001, "50 → about 15% less")
        XCTAssertEqual(RecoveryScore.volumeMultiplier(score: 10), 0.6, "Never less than 60%")
        XCTAssertEqual(RecoveryScore(score: 50, parts: []).volumeChangeText, "15% less")
        XCTAssertNil(RecoveryScore(score: 75, parts: []).volumeChangeText)
        let normal = StrainTarget.make(plannedLoad: 120, everydayLoad: 30, usualDailyLoad: 150, recovery: RecoveryScore(score: 75, parts: []))
        let tired = StrainTarget.make(plannedLoad: 120, everydayLoad: 30, usualDailyLoad: 150, recovery: RecoveryScore(score: 50, parts: []))
        XCTAssertLessThan(tired.middle, normal.middle)
        XCTAssertTrue(tired.reason.contains("15% less"))
    }

    func testFreshButTiredIsNotAGoodDay() throws {
        // Sleep 3, energy 2, not sore: used to show 76; now the 2 on energy caps it at 65.
        let tired = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                     checkIn: RecoveryCheckIn(sleep: 3, soreness: 1, energy: 2, legSoreness: 1)))
        XCTAssertEqual(tired.score, 65)
        XCTAssertEqual(tired.targetEffect, .lower)
        XCTAssertEqual(tired.parts.reduce(0) { $0 + $1.points }, tired.score, accuracy: 0.5)
        let bothTwos = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                        checkIn: RecoveryCheckIn(sleep: 2, soreness: 1, energy: 2, legSoreness: 1)))
        XCTAssertEqual(bothTwos.score, 58)
        let good = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                    checkIn: RecoveryCheckIn(sleep: 4, soreness: 1, energy: 4, legSoreness: 1)))
        XCTAssertEqual(good.score, 85)
    }

    func testCheckInOnlyRecovery() throws {
        // Legs count more than upper body: very sore legs pull it down further.
        let soreLegs = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                        checkIn: RecoveryCheckIn(sleep: 4, soreness: 2, energy: 4, legSoreness: 4)))
        let soreArms = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                        checkIn: RecoveryCheckIn(sleep: 4, soreness: 4, energy: 4, legSoreness: 2)))
        XCTAssertLessThan(soreLegs.score, soreArms.score)
        XCTAssertEqual(soreLegs.parts.map(\.name), ["Sleep rating", "Energy", "Legs", "Upper body"])
        // A great day, and one worst answer caps it.
        let great = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                     checkIn: RecoveryCheckIn(sleep: 5, soreness: 1, energy: 5, legSoreness: 1)))
        XCTAssertEqual(great.score, 93, "Not sore is a normal good day, not a bonus")
        let wrecked = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                       checkIn: RecoveryCheckIn(sleep: 5, soreness: 1, energy: 5, legSoreness: 5)))
        XCTAssertEqual(wrecked.score, 55, "Very sore legs cap it")
        XCTAssertEqual(wrecked.parts.reduce(0) { $0 + $1.points }, wrecked.score, accuracy: 0.5)
        let twoWorst = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil,
                                                        checkIn: RecoveryCheckIn(sleep: 1, soreness: 1, energy: 5, legSoreness: 5)))
        XCTAssertLessThanOrEqual(twoWorst.score, 45)
        // Sleep hours from Health share the sleep weight with the rating.
        let withHours = try XCTUnwrap(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: 7, usualSleepHours: 7,
                                                         checkIn: RecoveryCheckIn(sleep: 3, soreness: 3, energy: 3, legSoreness: 3)))
        XCTAssertEqual(withHours.score, 70)
        XCTAssertEqual(withHours.parts.first { $0.name == "Sleep" }?.share ?? 0, 0.175, accuracy: 0.001)
    }

    func testRecovery() {
        XCTAssertNil(RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil, checkIn: nil))
        let good = RecoveryScore.make(hrv: HRVSignal(today: 66, baseline: 60), restingHeartRate: RestingHeartRateSignal(today: 50, baseline: 52),
                                      sleepHours: 8.2, checkIn: nil)
        XCTAssertEqual(good?.band, .good)
        XCTAssertEqual(good?.score, 84)
        XCTAssertEqual(good?.targetEffect, .normal, "84 is as planned; 85+ allows more")
        let poor = RecoveryScore.make(hrv: HRVSignal(today: 45, baseline: 60), restingHeartRate: RestingHeartRateSignal(today: 60, baseline: 52),
                                      sleepHours: 5, checkIn: RecoveryCheckIn(sleep: 2, soreness: 4, energy: 2))
        XCTAssertEqual(poor?.band, .low)
        XCTAssertEqual(poor?.targetEffect, .lower)
        // Check-in alone still gives a score.
        let checkInOnly = RecoveryScore.make(hrv: nil, restingHeartRate: nil, sleepHours: nil, checkIn: RecoveryCheckIn(sleep: 3, soreness: 3, energy: 3))
        XCTAssertEqual(checkInOnly?.score, 70, "All 3s (a bit sore) shows as 70")
        XCTAssertEqual(checkInOnly?.targetEffect, .normal)
        XCTAssertEqual(checkInOnly?.parts.map(\.name), ["Sleep rating", "Energy", "Soreness"])
        XCTAssertEqual(checkInOnly?.parts.reduce(0) { $0 + $1.share } ?? 0, 1, accuracy: 0.001)
        // The parts' points add up to the score, and shares to 100%.
        if let good {
            XCTAssertEqual(good.parts.reduce(0) { $0 + $1.points }, good.score, accuracy: 0.5)
            XCTAssertEqual(good.parts.reduce(0) { $0 + $1.share }, 1, accuracy: 0.001)
            XCTAssertEqual(good.parts.first { $0.name == "HRV" }?.share ?? 0, 0.45 / 0.9, accuracy: 0.001)
        }
    }

    func testRecoveryScoringRules() throws {
        func score(hrv: HRVSignal? = nil, rhr: RestingHeartRateSignal? = nil, sleep: Double? = nil, usual: Double? = nil) -> Double? {
            RecoveryScore.make(hrv: hrv, restingHeartRate: rhr, sleepHours: sleep, usualSleepHours: usual, checkIn: nil)?
                .parts.first?.vsUsual.rounded()
        }
        // HRV: last night 10% low, but the 3-night average only 3% low, so a small dip.
        let smoothed = try XCTUnwrap(HRVSignal.assess(today: 54, history: Array(repeating: 60, count: 10), recent: [60, 60]))
        XCTAssertEqual(smoothed.recentNights, 3)
        XCTAssertEqual(smoothed.recentAverage, 58, accuracy: 0.001)
        XCTAssertEqual(smoothed.change, -0.1, accuracy: 0.001)
        XCTAssertEqual(score(hrv: smoothed), 44)
        XCTAssertTrue(smoothed.recentDescription.hasPrefix("3-night average 58 ms"))
        // Last night alone (what the app uses): a 20% dip, e.g. after drinks, shows in full.
        let afterDrinks = try XCTUnwrap(HRVSignal.assess(today: 48, history: Array(repeating: 60, count: 10)))
        XCTAssertEqual(afterDrinks.recentNights, 1)
        XCTAssertEqual(score(hrv: afterDrinks), 17)
        let part = try XCTUnwrap(RecoveryScore.make(hrv: afterDrinks, restingHeartRate: nil, sleepHours: nil, checkIn: nil)?.parts.first)
        XCTAssertTrue(part.detail.hasPrefix("Last night 48 ms"))
        XCTAssertTrue(part.rule.hasPrefix("Last night against your usual"))
        // ±30% spans the range.
        XCTAssertEqual(score(hrv: HRVSignal(today: 42, baseline: 60)), 0)
        XCTAssertEqual(score(hrv: HRVSignal(today: 78, baseline: 60)), 100)
        // Resting heart rate: 5 points a beat.
        XCTAssertEqual(score(rhr: RestingHeartRateSignal(today: 54, baseline: 52)), 40)
        // Sleep against their need (usual, kept to 7–9 h).
        XCTAssertEqual(score(sleep: 7.5, usual: 7.5), 50)
        XCTAssertEqual(score(sleep: 8.5, usual: 7.5), 75)
        XCTAssertEqual(score(sleep: 6, usual: 7.5), 13)
        XCTAssertEqual(score(sleep: 7, usual: 6), 50, "A short usual still aims for 7 hours")
        XCTAssertEqual(RecoveryScore.sleepNeed(usual: 10), 9)
        // Before there's a usual: the fixed scale.
        XCTAssertEqual(score(sleep: 6), 50)
    }

    func testDisplayScale() {
        XCTAssertEqual(RecoveryScore.shown(vsUsual: 0), 20)
        XCTAssertEqual(RecoveryScore.shown(vsUsual: 25), 50)
        XCTAssertEqual(RecoveryScore.shown(vsUsual: 50), 72)
        XCTAssertEqual(RecoveryScore.shown(vsUsual: 75), 87)
        XCTAssertEqual(RecoveryScore.shown(vsUsual: 100), 98)
        XCTAssertEqual(RecoveryScore.shown(vsUsual: 62.5), 79.5, accuracy: 0.001)
        XCTAssertEqual(RecoveryScore.vsUsual(fromShown: 72), 50, accuracy: 0.001)
        XCTAssertEqual(RecoveryScore(score: 30, parts: []).band, .low)
        XCTAssertEqual(RecoveryScore(score: 60, parts: []).band, .fair)
        XCTAssertEqual(RecoveryScore(score: 75, parts: []).band, .good)
        XCTAssertEqual(RecoveryScore(score: 90, parts: []).band, .great)
    }

    func testTargetFollowsPlanAndRecovery() {
        let hardDay = StrainTarget.make(plannedLoad: 240, everydayLoad: 25, usualDailyLoad: 100, recovery: nil)
        let restDay = StrainTarget.make(plannedLoad: 0, everydayLoad: 25, usualDailyLoad: 100, recovery: nil)
        XCTAssertGreaterThan(hardDay.middle, restDay.middle + 20)
        XCTAssertEqual(hardDay.high - hardDay.low, 14, accuracy: 0.001)
        let lowRecovery = RecoveryScore(score: 20, parts: [])
        let highRecovery = RecoveryScore(score: 85, parts: [])
        let eased = StrainTarget.make(plannedLoad: 240, everydayLoad: 25, usualDailyLoad: 100, recovery: lowRecovery)
        let pushed = StrainTarget.make(plannedLoad: 240, everydayLoad: 25, usualDailyLoad: 100, recovery: highRecovery)
        XCTAssertLessThan(eased.middle, hardDay.middle)
        XCTAssertGreaterThan(pushed.middle, hardDay.middle)
        XCTAssertTrue(eased.reason.contains("Recovery is 20"))
    }

    func testLegsAfterLegDayAndLongRun() {
        let quiet = (1...20).map { day in
            StrainActivity(id: "run\(day)", date: now.addingTimeInterval(-Double(day) * 86_400 - 3600), source: .run,
                           name: "Easy", load: day % 2 == 0 ? 100 : 0, legsShare: 1)
        }
        XCTAssertNotEqual(LegsLoad.make(activities: quiet, now: now, calendar: calendar).status, .tired)
        let heavy = quiet + [
            StrainActivity(id: "legs", date: now.addingTimeInterval(-20 * 3600), source: .lift, name: "Legs", load: 200, legsShare: 0.9),
            StrainActivity(id: "long", date: now.addingTimeInterval(-3 * 3600), source: .run, name: "Long run", load: 300, legsShare: 1)
        ]
        let legs = LegsLoad.make(activities: heavy, now: now, calendar: calendar)
        XCTAssertEqual(legs.status, .tired)
        XCTAssertNotNil(legs.usual)
        // Upper-body work doesn't tire the legs.
        let upper = StrainActivity(id: "push", date: now, source: .lift, name: "Push", load: 200, legsShare: 0)
        XCTAssertEqual(LegsLoad.fatigue(at: now, activities: [upper]), 0)
        XCTAssertEqual(LegsLoad.make(activities: [], now: now, calendar: calendar).status, .fresh)
    }

    func testReportCountsStepsOutsideWorkouts() {
        let today = calendar.startOfDay(for: now)
        let run = StrainActivity(id: "r", date: today.addingTimeInterval(8 * 3600), source: .run, name: "Easy run", load: 120, legsShare: 1,
                                 steps: StrainActivity.steps(meters: 11_000, running: true))
        let report = StrainReport.make(activities: [run], steps: [HealthDay(date: today, value: 18_000)], plannedLoadToday: 120,
                                       recovery: nil, now: now, calendar: calendar)
        let everyday = report.today.activities.first { $0.source == .steps }
        XCTAssertEqual(everyday?.load ?? 0, Strain.load(steps: 8000), accuracy: 0.5)
        XCTAssertEqual(report.today.load, 120 + 24, accuracy: 0.5)
        XCTAssertEqual(report.days.count, 30)
        XCTAssertNil(report.weekVsUsual)
        XCTAssertTrue(report.target.contains(report.today.strain))
    }

    func testEachPastDayHasItsOwnTarget() {
        let today = calendar.startOfDay(for: now)
        let hardDay = calendar.date(byAdding: .day, value: -3, to: today)!
        let restDay = calendar.date(byAdding: .day, value: -2, to: today)!
        let planned: [Date: Double] = [hardDay: StrainTarget.plannedLoad(minutes: 60, effort: 8)]
        let report = StrainReport.make(activities: [], steps: [], plannedLoadToday: 0, recovery: nil, now: now,
                                       calendar: calendar, plannedLoadByDay: planned)
        let hard = try! XCTUnwrap(report.dayTargets[hardDay])
        let rest = try! XCTUnwrap(report.dayTargets[restDay])
        XCTAssertGreaterThan(hard.middle, rest.middle + 10, "A planned hard day has a higher target than a rest day")
        XCTAssertEqual(report.dayTargets[today], report.target, "Today uses today's target")
        // Without a plan there are no per-day targets.
        let noPlan = StrainReport.make(activities: [], steps: [], plannedLoadToday: nil, recovery: nil, now: now, calendar: calendar)
        XCTAssertTrue(noPlan.dayTargets.isEmpty)
    }

    func testWeekVsUsual() {
        let today = calendar.startOfDay(for: now)
        let activities = (0..<28).map { day in
            StrainActivity(id: "\(day)", date: today.addingTimeInterval(-Double(day) * 86_400 + 3600), source: .run, name: "Run",
                           load: day < 7 ? 150 : 100, legsShare: 1)
        }
        let report = StrainReport.make(activities: activities, steps: [], plannedLoadToday: nil, recovery: nil, now: now, calendar: calendar)
        // 7 × 150 against (7 × 150 + 21 × 100) / 4.
        XCTAssertEqual(report.weekVsUsual ?? 0, 1050 / (3150.0 / 4), accuracy: 0.001)
    }

    func testSoreLegsMakeLegsTired() {
        let fresh = LegsLoad(current: 10, usual: nil, status: .fresh)
        XCTAssertEqual(fresh.feeling(nil).status, .fresh)
        XCTAssertEqual(fresh.feeling(2).status, .fresh)
        XCTAssertEqual(fresh.feeling(3).status, .ok)
        XCTAssertEqual(fresh.feeling(4).status, .tired)
        XCTAssertEqual(LegsLoad(current: 300, usual: nil, status: .tired).feeling(1).status, .tired, "Numbers still count when legs feel fine")
    }

    func testGymLoadCountsHeartRate() {
        let zones = HeartRateZones.make(age: 35, recordedMax: nil)  // max 184: zone 3 from 129, zone 4 from 147
        let effortOnly = Strain.gymLoad(durationSeconds: 3600, effort: 6, zoneSeconds: nil, averageHeartRate: nil, zones: zones)
        XCTAssertEqual(effortOnly.load, 180, accuracy: 0.01)
        XCTAssertFalse(effortOnly.usedHeartRate)
        // An hour in zone 3 counts 180 by heart rate; half that and half minutes × effort 8 (240).
        let hard = Strain.gymLoad(durationSeconds: 3600, effort: 8, zoneSeconds: [0, 0, 0, 3600, 0, 0], averageHeartRate: nil, zones: zones)
        XCTAssertEqual(hard.load, 210, accuracy: 0.01)
        XCTAssertTrue(hard.usedHeartRate)
        // Heart rate for half the session is scaled up to all of it.
        let half = Strain.gymLoad(durationSeconds: 3600, effort: 6, zoneSeconds: [0, 0, 1800, 0, 0, 0], averageHeartRate: nil, zones: zones)
        XCTAssertEqual(half.load, 150, accuracy: 0.01)
        // Under 30% covered isn't enough to go on: effort only (or the average, when there is one).
        let patchy = Strain.gymLoad(durationSeconds: 3600, effort: 6, zoneSeconds: [0, 600, 0, 0, 0, 0], averageHeartRate: nil, zones: zones)
        XCTAssertEqual(patchy.load, 180, accuracy: 0.01)
        XCTAssertFalse(patchy.usedHeartRate)
        let average = Strain.gymLoad(durationSeconds: 3600, effort: 6, zoneSeconds: nil, averageHeartRate: 150, zones: zones)
        XCTAssertEqual(average.load, (240 + 180) / 2, accuracy: 0.01)
        XCTAssertTrue(average.usedHeartRate)
    }

    func testCheckInIsAQuarterOfRecoveryWithAWatch() throws {
        let score = try XCTUnwrap(RecoveryScore.make(hrv: HRVSignal(today: 60, baseline: 60),
                                                     restingHeartRate: RestingHeartRateSignal(today: 52, baseline: 52),
                                                     sleepHours: 8, checkIn: RecoveryCheckIn(sleep: 1, soreness: 5, energy: 1)))
        XCTAssertEqual(score.parts.first { $0.name == "Your score" }?.share ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(score.parts.reduce(0) { $0 + $1.share }, 1, accuracy: 0.001)
    }
}
