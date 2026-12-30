import Foundation
import Observation
import SwiftData
import CoreLocation
import CoreMotion
import HealthKit
import TrainingEngine

/// Live state of a run: drives the engine from GPS (real or simulated) and a 1 s clock,
/// speaks announcements, and checkpoints the run.
@Observable
@MainActor
final class RunWorkoutModel {
    enum Phase { case ready, running, finished }

    struct Announcement: Identifiable {
        let id = UUID()
        let text: String
        let isCue: Bool
        let time: Double
    }

    let planned: PlannedSessionModel?
    let title: String
    let structure: RunStructure?
    let units: UnitSystem
    /// Simulated GPS playback speed (nil = real GPS).
    let simulationSpeed: Double?

    private(set) var phase: Phase = .ready
    private(set) var snapshot: RunSnapshot
    private(set) var announcements: [Announcement] = []
    private(set) var route: [RoutePoint] = []
    private(set) var authorization: CLAuthorizationStatus
    private(set) var hasGPSFix: Bool
    private(set) var log: RunLogModel?
    private(set) var finalSummary: RunSummary?
    /// The run is showing on the Apple Watch.
    private(set) var isMirroringToWatch = false
    /// Getting ready: the watch is showing Start while the phone goes in a pocket.
    private(set) var isGettingReady = false
    @ObservationIgnored private var readyHeartRateSource: RunHeartRateSource?
    @ObservationIgnored private var readyTimer: Timer?

    /// There's a watch to start the run from.
    var canStartOnWatch: Bool { WatchMirrorService.shared.isAvailable && !isSimulated }
    /// The phone couldn't open Kinetix on the watch (asleep or locked): ask the runner to.
    private(set) var watchNeedsOpening = false
    /// Goes up each time End is pressed on the watch (the run screen then finishes the run).
    private(set) var watchEndRequests = 0
    /// End requests the screen has acted on (one can arrive while the trainer is minimised).
    @ObservationIgnored var handledWatchEndRequests = 0
    /// Where heart rate comes from during this run (set when it starts).
    private(set) var heartRateSource: RunHeartRateSource = .watch

    /// Quick toggle on the run screen (also respects Settings).
    var paceCuesEnabled: Bool {
        didSet {
            var config = engine.config
            config.paceCuesEnabled = paceCuesEnabled
            engine.updateConfig(config)
        }
    }

    @ObservationIgnored private var engine: RunEngine
    private let context: ModelContext
    private let voice = VoiceCoach()
    @ObservationIgnored private let metronome = Metronome()
    /// A click at a set step rate over the music (remembered for next time).
    private(set) var metronomeOn = Metronome.storedEnabled
    private(set) var metronomeStepsPerMinute = Metronome.storedStepsPerMinute

    func setMetronome(_ on: Bool) {
        metronomeOn = on
        Metronome.storedEnabled = on
        updateMetronome()
    }

    func changeMetronome(by delta: Int) {
        metronomeStepsPerMinute = min(max(metronomeStepsPerMinute + delta, Metronome.range.lowerBound), Metronome.range.upperBound)
        Metronome.storedStepsPerMinute = metronomeStepsPerMinute
        if metronome.isPlaying { metronome.start(stepsPerMinute: metronomeStepsPerMinute) }
    }

    /// Clicking while running (not paused) with the metronome on.
    private func updateMetronome() {
        let shouldPlay = metronomeOn && phase == .running && !snapshot.isPaused
        if shouldPlay, !metronome.isPlaying {
            voice.keepsAudioActive = true
            metronome.start(stepsPerMinute: metronomeStepsPerMinute)
        } else if !shouldPlay, metronome.isPlaying {
            metronome.stop()
            voice.keepsAudioActive = false
        }
    }
    private let gps: GPSLocationSource?
    private let simulator: SimulatedLocationSource?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var lastCheckpoint = Date()
    // Simulation clock: simulated time advances `speed`× faster than real time.
    @ObservationIgnored private var clockOrigin = Date()
    @ObservationIgnored private var realOrigin = Date()
    @ObservationIgnored private let heartRateMonitor = HeartRateMonitor.shared
    @ObservationIgnored private var watchHeartRateQuery: HKQuery?
    private var lockScreen: WorkoutActivityController { .shared }
    @ObservationIgnored private var lastLockScreenKey: String?
    /// Identifies this run to the watch.
    @ObservationIgnored private let mirrorRunId = UUID()
    /// Wrist taps waiting to go out with the next frame.
    @ObservationIgnored private var pendingAlerts: [MirrorAlert] = []
    /// When the watch last sent live heart rate (Apple Health's slower readings are ignored meanwhile).
    @ObservationIgnored private var lastLiveWatchHeartRate: Date?

    private enum HeartRateOrigin { case strap, watchLive, health }

    /// The run built on the Record tab, if any.
    let custom: CustomRunWorkout?

    // MARK: Treadmill

    /// Where a treadmill run's distance comes from.
    enum TreadmillDistance: String, CaseIterable {
        /// The speed set on the treadmill (phone on the console): Kinetix counts from it.
        case setSpeed
        /// The phone's step counter (phone in a pocket or on an armband).
        case stepCounter
        /// A Bluetooth (FTMS) treadmill: distance and speed from the belt itself.
        case bluetooth
    }

    // MARK: Bluetooth treadmill

    @ObservationIgnored let treadmill = TreadmillMonitor.shared
    /// Belt distance at the start of the run, and since.
    @ObservationIgnored private var beltStartMeters: Double?
    @ObservationIgnored private var beltMeters: Double = 0
    /// Belt speed when the treadmill sends no distance (counted from the speed instead).
    @ObservationIgnored private var beltSpeedKmh: Double = 0
    /// The speed Kinetix wants the belt at for this step (km/h).
    private(set) var beltTargetKmh: Double?
    /// Counting down to a speed change ("Speeding up to … in 3, 2, 1").
    private(set) var speedChangeCountdown: Int?
    @ObservationIgnored private var speedChangeTask: Task<Void, Never>?

    /// Distance from the belt itself.
    var usesBluetoothTreadmill: Bool { isTreadmill && treadmillDistance == .bluetooth }
    /// Kinetix sets the belt speed for each step.
    var controlsTreadmill: Bool {
        usesBluetoothTreadmill && IntegrationSettings.shared.treadmillControl && treadmill.canControl
    }

    private func startBluetoothTreadmill(at now: Date) {
        beltStartMeters = nil
        beltMeters = 0
        treadmill.onReading = { [weak self] reading, _ in
            guard let self else { return }
            if let total = reading.totalMeters {
                if self.beltStartMeters == nil { self.beltStartMeters = total }
                self.beltMeters = max(0, total - (self.beltStartMeters ?? total))
            }
            let wasStopped = self.beltSpeedKmh < 0.5
            self.beltSpeedKmh = reading.speedKmh ?? self.beltSpeedKmh
            // The belt has just started: bring it to this step's speed.
            if wasStopped, self.beltSpeedKmh >= 0.5, self.controlsTreadmill, let target = self.beltTargetKmh {
                self.changeBeltSpeed(to: target)
            }
        }
        treadmill.connectToSaved()
        if controlsTreadmill { treadmill.requestControl() }
        if let first = structure?.segments.first {
            beltTargetKmh = beltSpeed(for: first)
        } else {
            beltTargetKmh = easyBeltSpeed
        }
        if controlsTreadmill {
            voice.speak((treadmill.reading?.speedKmh ?? 0) >= 0.5
                        ? "Treadmill run. Kinetix will set the speed for each step."
                        : "Treadmill run. Start the belt and Kinetix will set the speed for each step.")
            if (treadmill.reading?.speedKmh ?? 0) >= 0.5, let target = beltTargetKmh { changeBeltSpeed(to: target) }
        } else if let target = beltTargetKmh {
            voice.speak("Treadmill run. Set it to \(TreadmillSpeed.spoken(kilometresPerHour: target, units: units)).")
        }
    }

    private var easyBeltSpeed: Double {
        FTMS.speed(for: PaceZones(profile: profileForTreadmill).range(for: .easy), supported: treadmill.supportedSpeeds)
    }

    /// The belt speed for a step: its pace target, or easy for a step without one.
    private func beltSpeed(for segment: RunSegment) -> Double {
        segment.targetPace.map { FTMS.speed(for: $0, supported: treadmill.supportedSpeeds) } ?? easyBeltSpeed
    }

    /// A spoken 3-second countdown, then the new speed (cancelled by a pause or another change).
    private func changeBeltSpeed(to kmh: Double) {
        speedChangeTask?.cancel()
        let current = treadmill.reading?.speedKmh ?? beltSpeedKmh
        guard abs(current - kmh) >= 0.05 else { speedChangeCountdown = nil; return }
        let words = TreadmillSpeed.spoken(kilometresPerHour: kmh, units: units)
        voice.speak("\(kmh > current ? "Speeding up" : "Slowing") to \(words) in 3, 2, 1.")
        speedChangeTask = Task { @MainActor [weak self] in
            for count in stride(from: 3, through: 1, by: -1) {
                self?.speedChangeCountdown = count
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
            }
            guard let self, !Task.isCancelled, self.phase == .running, !self.snapshot.isPaused else {
                self?.speedChangeCountdown = nil
                return
            }
            self.speedChangeCountdown = nil
            self.treadmill.setSpeed(kmh)
        }
    }

    /// − / + while Kinetix controls the belt: a small change straight away (they asked for it).
    func nudgeBelt(by delta: Double) {
        let base = beltTargetKmh ?? treadmill.reading?.speedKmh ?? easyBeltSpeed
        let maximum = treadmill.supportedSpeeds?.maximum ?? 25
        let kmh = min(max(((base + delta) * 10).rounded() / 10, 1), maximum)
        beltTargetKmh = kmh
        speedChangeTask?.cancel()
        speedChangeCountdown = nil
        treadmill.setSpeed(kmh)
    }

    /// The run is over: the belt stops (if Kinetix controls it) and readings stop coming in.
    private func endBluetoothTreadmill() {
        guard usesBluetoothTreadmill else { return }
        speedChangeTask?.cancel()
        speedChangeCountdown = nil
        if controlsTreadmill { treadmill.stopBelt() }
        treadmill.onReading = nil
    }

    /// The big Stop belt button: stops the belt and pauses the run.
    func stopBelt() {
        speedChangeTask?.cancel()
        speedChangeCountdown = nil
        treadmill.stopBelt()
        if !snapshot.isPaused { togglePause() }
    }

    /// A treadmill run: no GPS (chosen on the start screen).
    var isTreadmill = false
    var treadmillDistance: TreadmillDistance = .setSpeed
    /// The speed the treadmill is set to (km/h), for "set speed" distance.
    private(set) var treadmillSpeedKmh: Double = 10
    @ObservationIgnored private let pedometer = CMPedometer()
    @ObservationIgnored private let altimeter = CMAltimeter()
    @ObservationIgnored private var altitudeFuser = AltitudeFuser()
    @ObservationIgnored private var pedometerMeters: Double = 0
    /// Treadmill with the watch on: its distance (from its motion sensors) beats the phone's steps.
    @ObservationIgnored private var watchMeters: Double?
    /// The step distance is coming from the watch.
    private(set) var usesWatchDistance = false

    private func receiveWatchDistance(_ meters: Double) {
        guard isTreadmill, meters >= 0 else { return }
        watchMeters = meters
        if !usesWatchDistance { usesWatchDistance = true }
    }
    @ObservationIgnored private var setSpeedMeters: Double = 0
    @ObservationIgnored private var lastIndoorTick: Date?

    /// The speed to set for this step's target pace, km/h.
    var treadmillTargetKmh: Double? {
        guard let segment = snapshot.segment else { return nil }
        return HillOnTreadmill.isHillRep(segment) ? hillSpeedKmh(segment) : segment.targetPace?.treadmillKilometresPerHour
    }

    /// The incline for this step on a hill session (nil when it isn't one).
    var treadmillInclinePercent: Double? {
        guard hasHillReps, let segment = snapshot.segment else { return nil }
        return HillOnTreadmill.isHillRep(segment) ? HillOnTreadmill.inclinePercent(for: segment) : HillOnTreadmill.flatPercent
    }

    /// A hill session: offer the treadmill with an incline.
    var hasHillReps: Bool { HillOnTreadmill.hasHillReps(structure) }

    /// The first hill's incline and speed, for the hint before starting.
    var hillHint: (incline: Double, kmh: Double)? {
        guard let hill = structure?.segments.first(where: HillOnTreadmill.isHillRep) else { return nil }
        return (HillOnTreadmill.inclinePercent(for: hill), hillSpeedKmh(hill))
    }

    func hillSpeedKmh(_ segment: RunSegment) -> Double {
        HillOnTreadmill.speedKmh(for: segment, thresholdPace: PaceZones(profile: profileForTreadmill).typicalPace(for: .threshold))
    }

    /// +/- on the run screen when they change the treadmill's speed.
    func changeTreadmillSpeed(by delta: Double) {
        treadmillSpeedKmh = min(max(((treadmillSpeedKmh + delta) * 10).rounded() / 10, 1), 30)
    }

    /// Treadmill: "What did the treadmill say?" The run is scaled to that distance before it's saved.
    func correctTreadmillDistance(to meters: Double) {
        guard let summary = finalSummary, meters > 0 else { return }
        finalSummary = summary.correctedDistance(to: meters, units: units)
    }

    /// Treadmill: the speed each part was really run at (nil keeps it as measured).
    func correctTreadmillSpeeds(_ speedsKmh: [Double?]) {
        guard let summary = finalSummary else { return }
        finalSummary = summary.correctedSpeeds(speedsKmh, units: units)
    }

    private func startTreadmill(at now: Date) {
        gps?.stop()
        lastIndoorTick = now
        if treadmillDistance == .bluetooth {
            startBluetoothTreadmill(at: now)
            return
        }
        // Start at this step's speed (or an easy pace when there's no target).
        if let target = structure?.segments.first?.targetPace?.treadmillKilometresPerHour {
            treadmillSpeedKmh = target
        } else {
            treadmillSpeedKmh = (PaceZones(profile: profileForTreadmill).typicalPace(for: .easy).kilometresPerHour * 2).rounded() / 2
        }
        // A first step with a target already said its speed.
        if structure?.segments.first?.targetPace == nil {
            voice.speak("Treadmill run. Set it to \(TreadmillSpeed.spoken(kilometresPerHour: treadmillSpeedKmh, units: units)).")
        }
    }

    /// The phone's step counter, for every run: steps for cadence and stride length, and on a
    /// treadmill (step-counter distance) the distance too. Not on simulated GPS runs.
    /// The barometer, for accurate climbs on outdoor runs (see `AltitudeFuser`).
    private func startBarometer() {
        guard !isTreadmill, !isSimulated, CMAltimeter.isRelativeAltitudeAvailable() else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let meters = data.relativeAltitude.doubleValue
            Task { @MainActor in self?.altitudeFuser.barometer(meters) }
        }
    }

    private func startStepCounter(at now: Date) {
        guard !(isSimulated && !isTreadmill), CMPedometer.isStepCountingAvailable() else { return }
        pedometer.startUpdates(from: now) { [weak self] data, _ in
            guard let data else { return }
            let steps = data.numberOfSteps.doubleValue
            let meters = data.distance?.doubleValue
            Task { @MainActor in
                guard let self, self.phase == .running else { return }
                if let meters { self.pedometerMeters = meters }
                self.engine.addSteps(total: steps, at: self.clockNow())
                // Outdoors, the step counter fills in while GPS has no fix (e.g. at the start).
                if let meters, !self.isTreadmill {
                    self.handle(self.engine.addStepDistance(totalMeters: meters, at: self.clockNow()))
                }
            }
        }
    }

    private var profileForTreadmill: AthleteProfile {
        ((try? context.fetch(FetchDescriptor<UserProfileModel>())) ?? []).first { !$0.isSoftDeleted }?.profile
            ?? AthleteProfile(runningExperience: .intermediate, liftingExperience: .intermediate, goal: .balancedHybrid,
                              trainingDays: [], equipment: .fullGym)
    }

    /// Each second: the treadmill's distance so far into the engine.
    private func feedTreadmill(at now: Date) {
        guard isTreadmill else { return }
        if let last = lastIndoorTick, !snapshot.isPaused {
            setSpeedMeters += treadmillSpeedKmh / 3.6 * max(0, now.timeIntervalSince(last))
            if treadmillDistance == .bluetooth, beltStartMeters == nil {
                // A treadmill that sends no distance: counted from its speed.
                beltMeters += beltSpeedKmh / 3.6 * max(0, now.timeIntervalSince(last))
            }
        }
        lastIndoorTick = now
        let total: Double
        switch treadmillDistance {
        case .setSpeed: total = setSpeedMeters
        case .stepCounter: total = watchMeters ?? pedometerMeters
        case .bluetooth: total = beltMeters
        }
        handle(engine.addIndoorDistance(totalMeters: total, at: now))
    }

    // MARK: Route

    /// Where the runner is on a planned route, for the run screen.
    struct RouteStatus: Equatable {
        var nextDirection: String?
        var distanceToNext: Double?
        var remainingMeters: Double
        var isOffRoute: Bool
        var isFinished: Bool
    }

    /// A route chosen on the Record tab to follow, with spoken directions.
    let plannedRoute: PlannedRoute?
    private(set) var routeStatus: RouteStatus?
    @ObservationIgnored private var guide: RouteGuide?

    init(planned: PlannedSessionModel?, custom: CustomRunWorkout? = nil, route: PlannedRoute? = nil, units: UnitSystem,
         settings: CoachingSettingsModel?, simulationSpeed: Double?, context: ModelContext) {
        self.planned = planned
        self.custom = custom
        self.plannedRoute = route.flatMap { $0.path.count > 1 ? $0 : nil }
        self.title = custom?.name ?? planned?.title ?? "Run"
        // A recorded run follows the runner's own workout even when it counts as a planned session.
        self.structure = custom.map(\.structure) ?? planned?.runStructure
        self.units = units
        self.simulationSpeed = simulationSpeed
        self.context = context

        let config = CoachingConfig(
            paceCueDelaySeconds: settings?.paceCueDelaySeconds ?? 20,
            toleranceSecondsPerKm: settings?.paceToleranceSecondsPerKm ?? 10,
            paceCuesEnabled: settings?.paceCuesEnabled ?? true,
            splitAnnouncementsEnabled: settings?.splitAnnouncementsEnabled ?? true,
            segmentAnnouncementsEnabled: settings?.segmentAnnouncementsEnabled ?? true,
            cuesDuringWarmUpCoolDown: settings?.cuesDuringWarmUpCoolDown ?? false,
            units: units
        )
        let engine = RunEngine(structure: structure, config: config)
        self.engine = engine
        self.snapshot = engine.snapshot()
        self.paceCuesEnabled = config.paceCuesEnabled

        let simulated = simulationSpeed != nil
        self.gps = simulated ? nil : GPSLocationSource()
        self.simulator = simulated ? SimulatedLocationSource(structure: structure, path: plannedRoute?.path ?? []) : nil
        self.authorization = simulated ? .authorizedWhenInUse : .notDetermined
        self.hasGPSFix = simulated

        if let plannedRoute {
            let guide = RouteGuide(route: plannedRoute, config: RouteGuide.Config(units: units))
            self.guide = guide
            self.routeStatus = Self.status(of: guide)
        }
        voice.voiceIdentifier = settings?.voiceIdentifier
        voice.volume = Float(settings?.cueVolume ?? 1)
        configureSources()
    }

    var isSimulated: Bool { simulationSpeed != nil }

    /// Pre-filled answer for "How hard was that run?".
    var typicalEffort: Double { custom?.type.typicalEffort ?? planned?.plannedEffort ?? 5 }

    /// Both a chest strap and the watch could give heart rate, so ask which to use.
    var shouldAskHeartRateSource: Bool {
        IntegrationSettings.shared.heartRateSensorID != nil && WatchMirrorService.shared.isAvailable
    }

    /// The paired strap's name, for the question.
    var strapName: String { IntegrationSettings.shared.heartRateSensorName ?? "Chest strap" }

    var needsPermission: Bool {
        !isSimulated && !isTreadmill && (authorization == .denied || authorization == .restricted)
    }

    // MARK: Lifecycle

    /// Call when the ready screen appears: asks for location permission and warms up GPS.
    func prepare() {
        // Wake the paired heart rate strap so it's connected by the time the run starts.
        heartRateMonitor.connectToSaved()
        guard let gps else { return }
        authorization = gps.authorizationStatus
        gps.requestPermission()
        gps.warmUp()
    }

    /// Gets ready to run: opens the run on the watch, which shows Start (turn the crown or press
    /// it) so the phone can go in a pocket first. Nothing is timed until then; starting on the
    /// phone still works. Without a watch, the run just starts.
    func getReady(heartRateSource chosen: RunHeartRateSource? = nil) {
        guard phase == .ready, !isGettingReady else { return }
        guard canStartOnWatch else {
            start(heartRateSource: chosen)
            return
        }
        readyHeartRateSource = chosen
        isGettingReady = true
        // Keeps GPS warm, and Kinetix running, once the phone is locked in a pocket. Readings
        // aren't counted until the run starts.
        if !isTreadmill { gps?.start() }
        startMirroring()
        publishReady()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishReady() }
        }
        RunLoop.main.add(timer, forMode: .common)
        readyTimer = timer
    }

    /// Leaving the ready screen without starting: the watch goes back to its list.
    func cancelGettingReady() {
        guard isGettingReady else { return }
        isGettingReady = false
        readyTimer?.invalidate()
        readyTimer = nil
        gps?.stop()
        stopMirroring(saved: false)
    }

    /// The ready screen for the watch: Start, and whether GPS is ready.
    private func publishReady() {
        guard isGettingReady, isMirroringToWatch, phase == .ready else { return }
        var frame = MirrorFrame(runId: mirrorRunId, title: title, units: units, isStructured: structure != nil,
                                snapshot: engine.snapshot(), sentAt: .now)
        frame.isReady = true
        frame.gpsReady = isTreadmill || hasGPSFix
        WatchMirrorService.shared.publish(frame)
    }

    /// Starts the run. `heartRateSource` is the answer to "Heart rate from?" when it was asked.
    func start(heartRateSource chosen: RunHeartRateSource? = nil) {
        guard phase == .ready else { return }
        if isGettingReady {
            isGettingReady = false
            readyTimer?.invalidate()
            readyTimer = nil
        }
        if let chosen { IntegrationSettings.shared.runHeartRateSource = chosen }
        heartRateSource = chosen ?? (IntegrationSettings.shared.heartRateSensorID != nil ? .strap : .watch)
        realOrigin = .now
        clockOrigin = .now
        let now = clockNow()
        voice.prepare()
        log = RunService.begin(planned: planned, title: title, simulated: isSimulated && !isTreadmill, recordType: custom?.type,
                               treadmill: isTreadmill, in: context, now: now)
        phase = .running
        handle(engine.start(at: now))
        startStepCounter(at: now)
        startBarometer()
        if isTreadmill {
            startTreadmill(at: now)
        } else {
            gps?.start()
            simulator?.start()
        }
        startHeartRate(from: now)
        updateMetronome()
        startMirroring()
        ActiveWorkout.shared.togglePause = { [weak self] in self?.togglePause() }
        lockScreen.start(title: title, kind: "run", state: .run(snapshot, units: units, now: .now))
        lastTick = now
        lastCheckpoint = now
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func togglePause() {
        let now = clockNow()
        if snapshot.isPaused {
            engine.resume(at: now)
            simulator?.start()
            if controlsTreadmill {
                // The belt starts again after a countdown, then goes back to this step's speed.
                voice.speak("Resumed. Belt starting in 3, 2, 1.")
                speedChangeTask?.cancel()
                speedChangeTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(3.6))
                    guard let self, !Task.isCancelled, !self.snapshot.isPaused else { return }
                    self.treadmill.resumeBelt()
                }
            } else {
                voice.speak("Resumed.")
            }
        } else {
            engine.pause(at: now)
            simulator?.stop()
            if controlsTreadmill {
                speedChangeTask?.cancel()
                speedChangeCountdown = nil
                treadmill.pauseBelt()
                voice.speak("Paused. Belt stopping.")
            } else {
                voice.speak("Paused.")
            }
        }
        snapshot = engine.snapshot()
        updateMetronome()
        updateLockScreen(important: true)
        publishToWatch()
    }

    func skipSegment() {
        handle(engine.skipSegment(at: clockNow()))
        snapshot = engine.snapshot()
        publishToWatch()
    }

    /// In a recovery step: 30 seconds more rest.
    var canAddRest: Bool { phase == .running && engine.canAddRest }

    func addRest() {
        guard engine.addRest(seconds: 30, at: clockNow()) else { return }
        snapshot = engine.snapshot()
        voice.speak("30 seconds more rest.")
        publishToWatch()
    }

    // MARK: Track mode

    /// The GPS looks like a running track and track mode isn't on: offered on the run screen.
    private(set) var trackSuggested = false
    /// The lane picked for track mode (1 unless they choose another).
    var trackLane = 1
    @ObservationIgnored private var trackSuggestionDismissed = false
    @ObservationIgnored private var lastTrackCheck = Date.distantPast

    var isTrackModeOn: Bool { engine.isTrackModeOn }

    /// Every 15 seconds: does the last lap of GPS look like a track?
    private func checkForTrack(at now: Date) {
        guard !trackSuggestionDismissed, !trackSuggested, !engine.isTrackModeOn, simulator == nil,
              now.timeIntervalSince(lastTrackCheck) >= 15 else { return }
        lastTrackCheck = now
        if engine.looksLikeTrack() {
            trackSuggested = true
            voice.speak("Looks like you're on a running track. Turn on track mode for accurate distance.")
            if isMirroringToWatch { pendingAlerts.append(.newStep) }
            publishToWatch()
        }
    }

    func useTrack(lane: Int) {
        trackLane = lane
        engine.useTrack(lane: lane)
        trackSuggested = false
        snapshot = engine.snapshot()
        voice.speak(snapshot.trackLane != nil ? "Track mode on, lane \(lane)." : "Track mode on. It'll lock to the track after a lap.")
        publishToWatch()
    }

    func changeTrackLane(_ lane: Int) {
        trackLane = lane
        engine.changeTrackLane(lane)
        snapshot = engine.snapshot()
        publishToWatch()
    }

    func stopTrack() {
        engine.stopTrack()
        trackSuggestionDismissed = true
        snapshot = engine.snapshot()
        publishToWatch()
    }

    func dismissTrackSuggestion() {
        trackSuggested = false
        trackSuggestionDismissed = true
        publishToWatch()
    }

    /// Marks a lap (from the watch's gestures or Lap button).
    func markLap() {
        let lap = engine.markLap(at: clockNow())
        snapshot = engine.snapshot()
        let text = Announcer.lap(lap, units: units)
        announcements.append(Announcement(text: text, isCue: false, time: snapshot.elapsedSeconds))
        if announcements.count > 20 { announcements.removeFirst() }
        voice.speak(text)
        publishToWatch()
    }

    /// Undoes the last skip or lap (the watch's "Undo").
    func undoLastControl() {
        guard engine.undoLastControl(at: clockNow()) else { return }
        snapshot = engine.snapshot()
        voice.speak(Announcer.undone)
        publishToWatch()
    }

    /// Stops tracking and returns the summary for the effort sheet.
    func stop() -> RunSummary {
        timer?.invalidate()
        timer = nil
        endBluetoothTreadmill()
        pedometer.stopUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        gps?.stop()
        simulator?.stop()
        voice.stop()
        stopHeartRate()
        lockScreen.end()
        ActiveWorkout.shared.togglePause = nil
        let summary = engine.summary()
        finalSummary = summary
        phase = .finished
        updateMetronome()
        if isMirroringToWatch {
            WatchMirrorService.shared.sendWrapUp(RunWrapUp(runId: mirrorRunId, title: title, units: units, summary: summary))
        }
        stopMirroring(saved: true)
        return summary
    }

    func save(effort: Double) {
        guard let log, let summary = finalSummary else { return }
        RunService.finish(summary, log: log, planned: planned, effort: effort, in: context)
    }

    func discard() {
        timer?.invalidate()
        endBluetoothTreadmill()
        pedometer.stopUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        gps?.stop()
        simulator?.stop()
        metronome.stop()
        voice.keepsAudioActive = false
        voice.stop()
        stopHeartRate()
        lockScreen.end()
        ActiveWorkout.shared.togglePause = nil
        stopMirroring(saved: false)
        if let log { RunService.discard(log, in: context) }
    }

    /// Leaves the screen keeping what was recorded (as an unfinished run).
    func abandonKeepingData() {
        _ = stop()
        if let log, let summary = finalSummary { RunService.checkpoint(summary, into: log, in: context) }
    }

    // MARK: Internals

    /// Throttled lock-screen update; a new step or pace status goes out straight away.
    private func updateLockScreen(important: Bool = false) {
        let key = "\(snapshot.segmentIndex ?? -1)-\(String(describing: snapshot.paceStatus))-\(snapshot.isPaused)"
        let changed = key != lastLockScreenKey
        lastLockScreenKey = key
        lockScreen.update(.run(snapshot, units: units, now: .now), important: important || changed)
    }

    /// Heart rate from the chosen source: a Bluetooth strap, or the Apple Watch (live from
    /// the mirrored run, or through Apple Health when the watch is recording a workout).
    private func startHeartRate(from start: Date) {
        if heartRateSource == .strap {
            heartRateMonitor.onHeartRate = { [weak self] bpm, _ in self?.receiveHeartRate(bpm, from: .strap) }
        } else {
            // The watch was chosen: let the strap go (saves its battery).
            heartRateMonitor.disconnect()
        }
        if IntegrationSettings.shared.useWatchHeartRate {
            watchHeartRateQuery = HealthService.shared.startLiveHeartRate(from: Date.now.addingTimeInterval(-60)) { [weak self] bpm, _ in
                self?.receiveHeartRate(bpm, from: .health)
            }
        }
    }

    private func stopHeartRate() {
        heartRateMonitor.onHeartRate = nil
        heartRateMonitor.disconnect()
        HealthService.shared.stop(watchHeartRateQuery)
        watchHeartRateQuery = nil
    }

    private func receiveHeartRate(_ bpm: Double, from origin: HeartRateOrigin) {
        guard phase == .running else { return }
        let strapInUse = heartRateSource == .strap && heartRateMonitor.isConnected
        switch origin {
        case .strap:
            guard heartRateSource == .strap else { return }
        case .watchLive:
            // A strap that was chosen and is connected wins.
            guard !strapInUse else { return }
            lastLiveWatchHeartRate = .now
        case .health:
            // Apple Health's readings are slower: only used when nothing better is coming in.
            guard !strapInUse else { return }
            if let last = lastLiveWatchHeartRate, Date.now.timeIntervalSince(last) < 15 { return }
        }
        engine.addHeartRate(bpm, at: clockNow())
        snapshot = engine.snapshot()
    }

    // MARK: Apple Watch

    private func startMirroring() {
        // Already open on the watch from getting ready: just carry on.
        if isMirroringToWatch {
            publishToWatch()
            return
        }
        let handlers = WatchMirrorService.Handlers(
            command: { [weak self] command in self?.handleWatch(command) },
            heartRate: { [weak self] bpm, _ in self?.receiveHeartRate(bpm, from: .watchLive) },
            watchStatus: { [weak self] showing in self?.watchNeedsOpening = !showing },
            distance: { [weak self] meters in self?.receiveWatchDistance(meters) }
        )
        isMirroringToWatch = WatchMirrorService.shared.begin(runId: mirrorRunId, handlers: handlers, indoor: isTreadmill)
        publishToWatch()
    }

    private func stopMirroring(saved: Bool) {
        guard isMirroringToWatch else { return }
        isMirroringToWatch = false
        watchNeedsOpening = false
        WatchMirrorService.shared.end(saved: saved)
    }

    /// Sends the run screen (and any wrist taps) to the watch.
    private func publishToWatch() {
        guard isMirroringToWatch, phase == .running else { return }
        var shown = snapshot
        shown.isTrackSuggested = trackSuggested ? true : nil
        let frame = MirrorFrame(runId: mirrorRunId, title: title, units: units, isStructured: structure != nil,
                                snapshot: shown, alerts: pendingAlerts, sentAt: .now)
        pendingAlerts = []
        WatchMirrorService.shared.publish(frame)
    }

    private func handleWatch(_ command: MirrorCommand) {
        if phase == .ready {
            // Turned the crown or pressed Start on the watch.
            if command == .start, isGettingReady { start(heartRateSource: readyHeartRateSource) }
            if command == .sync { publishReady() }
            return
        }
        guard phase == .running else { return }
        switch command {
        case .pause: if !snapshot.isPaused { togglePause() }
        case .resume: if snapshot.isPaused { togglePause() }
        case .skipStep: skipSegment()
        case .lap: markLap()
        case .undo: undoLastControl()
        case .startSet, .finishSet, .sync, .next, .start: break // gym / functional only, or handled by the mirror link
        case .addRest: addRest()
        case .useTrack: useTrack(lane: trackLane)
        case .stopTrack: stopTrack()
        case .end: watchEndRequests += 1
        }
    }

    private func configureSources() {
        gps?.onSample = { [weak self] sample in self?.receive(sample) }
        gps?.onAuthorizationChange = { [weak self] status in self?.authorization = status }
        simulator?.onSample = { [weak self] sample in self?.receive(sample) }
    }

    private func clockNow() -> Date {
        guard let speed = simulationSpeed else { return .now }
        return clockOrigin.addingTimeInterval(Date.now.timeIntervalSince(realOrigin) * speed)
    }

    private func receive(_ gpsSample: LocationSample) {
        if gpsSample.horizontalAccuracy >= 0 && gpsSample.horizontalAccuracy <= 30 { hasGPSFix = true }
        guard phase == .running else { return }
        var sample = gpsSample
        sample.altitude = altitudeFuser.fuse(gps: gpsSample.altitude)
        handle(engine.addLocation(sample))
        snapshot = engine.snapshot()
        // Something happened (new step, cue, split): tell the watch now rather than on the next tick.
        if !pendingAlerts.isEmpty { publishToWatch() }
        if !snapshot.isPaused, route.last.map({ $0.latitude != sample.latitude }) ?? true {
            route.append(RoutePoint(latitude: sample.latitude, longitude: sample.longitude, elapsed: snapshot.elapsedSeconds,
                                     altitude: sample.altitude))
        }
        followRoute(sample)
    }

    private func followRoute(_ sample: LocationSample) {
        guard var guide, !snapshot.isPaused, sample.horizontalAccuracy >= 0, sample.horizontalAccuracy <= 50 else { return }
        let events = guide.update(latitude: sample.latitude, longitude: sample.longitude)
        self.guide = guide
        let status = Self.status(of: guide)
        if status != routeStatus { routeStatus = status }
        for event in events {
            let text = event.announcement(units: units)
            announcements.append(Announcement(text: text, isCue: event == .offRoute, time: snapshot.elapsedSeconds))
            if announcements.count > 20 { announcements.removeFirst() }
            voice.speak(text)
        }
    }

    private static func status(of guide: RouteGuide) -> RouteStatus {
        RouteStatus(nextDirection: guide.nextInstruction?.text,
                    distanceToNext: guide.distanceToNext.map { ($0 / 10).rounded() * 10 },
                    remainingMeters: (guide.remainingMeters / 10).rounded() * 10,
                    isOffRoute: guide.isOffRoute, isFinished: guide.isFinished)
    }

    private func tick() {
        guard phase == .running else { return }
        let now = clockNow()
        if let simulator, !snapshot.isPaused {
            simulator.advance(by: now.timeIntervalSince(lastTick), clockNow: now)
        }
        lastTick = now
        feedTreadmill(at: now)
        handle(engine.tick(at: now))
        snapshot = engine.snapshot()
        if !isTreadmill { checkForTrack(at: now) }
        updateLockScreen()
        publishToWatch()
        if now.timeIntervalSince(lastCheckpoint) >= 30, let log {
            lastCheckpoint = now
            RunService.checkpoint(engine.summary(), into: log, in: context)
        }
    }

    private func handle(_ events: [RunEvent]) {
        for event in events {
            let isCue: Bool
            if case .paceCue = event { isCue = true } else { isCue = false }
            if isMirroringToWatch { pendingAlerts.append(MirrorAlert(event: event)) }
            // Treadmill: a new step with a pace target means a new speed to set.
            if usesBluetoothTreadmill, case .segmentStarted(let index, let segment, _) = event {
                // Kinetix sets the belt (after a countdown), or says the speed to set. The first
                // step is handled when the treadmill part of the run starts.
                if index > 0 {
                    let kmh = beltSpeed(for: segment)
                    beltTargetKmh = kmh
                    if controlsTreadmill {
                        if (treadmill.reading?.speedKmh ?? beltSpeedKmh) >= 0.5 { changeBeltSpeed(to: kmh) }
                    } else if segment.targetPace != nil {
                        voice.speak("Treadmill to \(TreadmillSpeed.spoken(kilometresPerHour: kmh, units: units)).")
                    }
                }
            } else if isTreadmill, case .segmentStarted(_, let segment, _) = event, let target = segment.targetPace {
                let kmh = target.treadmillKilometresPerHour
                if treadmillDistance == .setSpeed { treadmillSpeedKmh = kmh }
                voice.speak("Treadmill to \(TreadmillSpeed.spoken(kilometresPerHour: kmh, units: units)).")
            }
            // Hill reps on a treadmill: the incline (and speed) for each hill, flat again after.
            if isTreadmill, case .segmentStarted(let index, let segment, _) = event {
                if HillOnTreadmill.isHillRep(segment) {
                    let kmh = hillSpeedKmh(segment)
                    var text = "Incline to \(Int(HillOnTreadmill.inclinePercent(for: segment))) percent"
                    if !usesBluetoothTreadmill {
                        if treadmillDistance == .setSpeed { treadmillSpeedKmh = kmh }
                        text += ", speed \(TreadmillSpeed.spoken(kilometresPerHour: kmh, units: units))"
                    }
                    voice.speak(text + ".")
                } else if index > 0, let segments = structure?.segments, index - 1 < segments.count,
                          HillOnTreadmill.isHillRep(segments[index - 1]) {
                    voice.speak("Incline down to \(Int(HillOnTreadmill.flatPercent)) percent.")
                }
            }
            // Step changes come through silently when step announcements are off.
            guard !event.announcement.isEmpty else { continue }
            announcements.append(Announcement(text: event.announcement, isCue: isCue, time: snapshot.elapsedSeconds))
            if announcements.count > 20 { announcements.removeFirst() }
            voice.speak(event.announcement)
        }
    }
}
