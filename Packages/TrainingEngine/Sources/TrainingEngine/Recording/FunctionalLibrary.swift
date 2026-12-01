import Foundation

/// A group of ready-made functional workouts ("EMOMs and AMRAPs").
public struct FunctionalLibraryGroup: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var workouts: [FunctionalWorkout]
}

/// Ready-made functional workouts: Hyrox simulations and race-pace work, EMOMs and AMRAPs,
/// chippers and ladders, and engine (conditioning) sessions. Sled, carry, lunge and wall-ball
/// weights follow the Hyrox division; start one as it is or edit a copy.
public enum FunctionalLibrary {
    public static func groups(division: HyroxDivision = .openMen, treadmill: Bool = false) -> [FunctionalLibraryGroup] {
        let race = HyroxSimulation.workout(division: division, treadmill: treadmill).stations
        func station(_ kind: FunctionalStation.Kind) -> FunctionalStation {
            var found = race.first { $0.kind == kind } ?? FunctionalStation(kind: kind)
            found.id = UUID()
            return found
        }
        func with(_ kind: FunctionalStation.Kind, _ target: FunctionalTarget) -> FunctionalStation {
            var found = station(kind)
            found.target = target
            return found
        }
        func run(_ meters: Double, pace: PaceZone? = nil, name: String? = nil) -> FunctionalStation {
            FunctionalStation(kind: .run, name: name, target: .meters(meters), pace: pace.map { .zone($0) }, treadmill: treadmill)
        }
        let men = division == .openMen || division == .proMen
        let kettlebell: Double = men ? 24 : 16
        let dumbbell: Double = men ? 15 : 10
        func exercise(_ id: String, _ name: String, _ target: FunctionalTarget, weight: Double? = nil) -> FunctionalStation {
            FunctionalStation(kind: .exercise, exerciseId: id, name: name, target: target, weightKg: weight)
        }
        func balls(_ reps: Int) -> FunctionalStation { with(.wallBalls, .reps(reps)) }
        func burpees(_ reps: Int) -> FunctionalStation { exercise("burpee", "Burpees", .reps(reps)) }
        func swings(_ reps: Int) -> FunctionalStation { exercise("kettlebell-swing", "Kettlebell swings", .reps(reps), weight: kettlebell) }
        func thrusters(_ reps: Int) -> FunctionalStation { exercise("thruster", "Dumbbell thrusters", .reps(reps), weight: dumbbell) }

        let hyrox = FunctionalLibraryGroup(
            id: "hyrox", name: "Hyrox simulations and race pace", summary: "Race-order stations, half sims and compromised running",
            workouts: [
                FunctionalWorkout(name: "Half Hyrox", format: .rounds(1),
                                  stations: Array(HyroxSimulation.workout(division: division, treadmill: treadmill).stations.prefix(8))
                                    .map { var s = $0; s.id = UUID(); return s }),
                FunctionalWorkout(name: "Back half Hyrox", format: .rounds(1),
                                  stations: Array(HyroxSimulation.workout(division: division, treadmill: treadmill).stations.suffix(8))
                                    .map { var s = $0; s.id = UUID(); return s }),
                FunctionalWorkout(name: "Stations only", format: .rounds(1),
                                  stations: race.filter { $0.kind != .run }.map { var s = $0; s.id = UUID(); return s }),
                FunctionalWorkout(name: "Race-pace 1 km repeats", format: .rounds(4),
                                  stations: [run(1000, pace: .threshold, name: "Run at race pace"), with(.rest, .seconds(90))]),
                FunctionalWorkout(name: "Compromised running: wall balls", format: .rounds(4),
                                  stations: [run(1000, pace: .threshold), balls(25)]),
                FunctionalWorkout(name: "Compromised running: sled and lunges", format: .rounds(3),
                                  stations: [with(.sledPush, .meters(25)), run(500, pace: .threshold), with(.sandbagLunges, .meters(50)), run(500, pace: .threshold)]),
                FunctionalWorkout(name: "Roxzone repeats", format: .rounds(5),
                                  stations: [run(400, pace: .interval), with(.burpeeBroadJumps, .meters(20)), with(.farmersCarry, .meters(50))])
            ])

        let clock = FunctionalLibraryGroup(
            id: "clock", name: "EMOMs and AMRAPs", summary: "On the clock: a station every minute, or as many rounds as you can",
            workouts: [
                FunctionalWorkout(name: "EMOM 20: Hyrox mix", format: .emom(every: 60, rounds: 20),
                                  stations: [with(.row, .calories(14)), balls(15), with(.ski, .calories(12)), burpees(10)]),
                FunctionalWorkout(name: "EMOM 12: ski and wall balls", format: .emom(every: 60, rounds: 12),
                                  stations: [with(.ski, .calories(12)), balls(12)]),
                FunctionalWorkout(name: "EMOM 16: swings and burpees", format: .emom(every: 60, rounds: 16),
                                  stations: [swings(15), burpees(10)]),
                FunctionalWorkout(name: "AMRAP 20: run, swing, push", format: .amrap(cap: 20 * 60),
                                  stations: [run(400), swings(15), exercise("push-up", "Push-ups", .reps(10))]),
                FunctionalWorkout(name: "AMRAP 12: thrusters and burpees", format: .amrap(cap: 12 * 60),
                                  stations: [thrusters(10), burpees(10)]),
                FunctionalWorkout(name: "AMRAP 15: row, lunge, wall ball", format: .amrap(cap: 15 * 60),
                                  stations: [with(.row, .meters(250)), with(.sandbagLunges, .meters(20)), balls(15)]),
                FunctionalWorkout(name: "Tabata: burpees and swings", format: .intervals(work: 20, rest: 10, rounds: 4),
                                  stations: [burpees(0).with(target: .seconds(20)), swings(0).with(target: .seconds(20))])
            ])

        let chippers = FunctionalLibraryGroup(
            id: "chippers", name: "Chippers and ladders", summary: "One long list to chip away at, or reps that climb and fall",
            workouts: [
                FunctionalWorkout(name: "The 50s chipper", format: .rounds(1),
                                  stations: [balls(50), swings(50), with(.sandbagLunges, .meters(50)), burpees(50), with(.row, .calories(50))]),
                FunctionalWorkout(name: "Hyrox chipper", format: .rounds(1),
                                  stations: [with(.ski, .meters(500)), with(.sledPush, .meters(25)), with(.sledPull, .meters(25)),
                                             with(.burpeeBroadJumps, .meters(40)), with(.row, .meters(500)), with(.farmersCarry, .meters(100)),
                                             with(.sandbagLunges, .meters(50)), balls(50)]),
                FunctionalWorkout(name: "21-15-9: wall balls and burpees", format: .rounds(1),
                                  stations: [21, 15, 9].flatMap { [balls($0), burpees($0)] }),
                FunctionalWorkout(name: "Ladder 2 to 10: thrusters and burpees", format: .rounds(1),
                                  stations: [2, 4, 6, 8, 10].flatMap { [thrusters($0), burpees($0)] }),
                FunctionalWorkout(name: "Run ladder: 200 to 1000 m", format: .rounds(1),
                                  stations: [200.0, 400, 600, 800, 1000].flatMap { [run($0, pace: .threshold), balls(10)] })
            ])

        let engine = FunctionalLibraryGroup(
            id: "engine", name: "Engine and conditioning", summary: "Steady machine and run work to build your aerobic engine",
            workouts: [
                FunctionalWorkout(name: "Engine builder", format: .rounds(5),
                                  stations: [with(.row, .meters(500)), with(.ski, .meters(500)), run(400)]),
                FunctionalWorkout(name: "Long engine", format: .rounds(3),
                                  stations: [with(.row, .meters(2000)), with(.ski, .meters(1500)), run(1000, pace: .easy)]),
                FunctionalWorkout(name: "30/30 machines", format: .intervals(work: 30, rest: 30, rounds: 6),
                                  stations: [with(.ski, .seconds(30)), with(.row, .seconds(30)), with(.bike, .seconds(30))]),
                FunctionalWorkout(name: "Bike and run", format: .rounds(4),
                                  stations: [with(.bike, .calories(20)), run(800, pace: .threshold), with(.rest, .seconds(60))]),
                FunctionalWorkout(name: "Steady erg 30", format: .rounds(1),
                                  stations: [with(.row, .seconds(600)), with(.ski, .seconds(600)), with(.bike, .seconds(600))])
            ])

        return [hyrox, clock, chippers, engine]
    }
}

extension FunctionalStation {
    /// This station with another target.
    public func with(target: FunctionalTarget) -> FunctionalStation {
        var copy = self
        copy.target = target
        return copy
    }
}
