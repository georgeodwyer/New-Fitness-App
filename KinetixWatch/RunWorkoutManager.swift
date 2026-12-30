import Foundation
import Observation
import HealthKit
import CoreLocation
import WatchKit
import AVFoundation
import TrainingEngine

/// Runs a workout on the watch on its own: an Apple Health workout session (keeps the app
/// running with the screen down, records heart rate and saves the workout), GPS from the
/// watch, and the same run engine as the iPhone for pace targets, steps and cues, which
/// arrive as wrist taps and, through AirPods or the speaker, spoken prompts.
///
/// It can also mirror a run recorded on the iPhone: the phone opens the watch app, which
/// starts a workout session (to stay awake and read heart rate) and shows the phone's run
/// screen, tapping the wrist when the phone says to. Buttons and heart rate go back to the
/// phone, which saves the run, so the watch throws its own copy of the workout away.
@Observable
@MainActor
final class RunWorkoutManager: NSObject {
    enum Phase: Equatable { case idle, starting, running, finished }
    enum Mode: Equatable { case standalone, mirroring }

    static let shared = RunWorkoutManager()

    private(set) var phase: Phase = .idle
    private(set) var snapshot: RunSnapshot?
    private(set) var summary: RunSummary?
    private(set) var option: WatchRunOption?
    private(set) var startedAt: Date?
    private(set) var finishedAt: Date?
    private(set) var lastMessage: String?
    private(set) var errorText: String?
    var voiceEnabled = true
    private(set) var mode: Mode = .standalone
    /// No word from the phone for a while during a mirrored run.
    private(set) var isPhoneLinkStale = false
    /// Shown on the run list after a mirrored run, e.g. "Run finished on your iPhone".
    private(set) var notice: String?
    /// A run recorded on the iPhone just finished: its summary, shown until Done.
    private(set) var phoneWrapUp: RunWrapUp?
    /// The phone's summary, kept until its "ended" message arrives.
    @ObservationIgnored private var pendingWrapUp: RunWrapUp?
    private(set) var mirrorIsStructured = false
    /// The phone's run is getting ready: show Start (crown or button) until it begins.
    private(set) var mirrorIsReady = false
    /// Getting ready: the phone has a good GPS fix.
    private(set) var mirrorGPSReady = false
    private(set) var mirrorUnits: UnitSystem?
    @ObservationIgnored private var mirrorRunId: UUID?
    @ObservationIgnored private var lastFrameAt: Date?
    @ObservationIgnored private var lastSyncAsk = Date.distantPast
    /// When Start/Finish set was last sent and the phone hasn't confirmed it yet (gym).
    @ObservationIgnored private var pendingGymCommandAt: Date?
    /// "Join iPhone workout" was pressed and the phone hasn't answered yet.
    private(set) var isLookingForPhoneWorkout = false
    @ObservationIgnored private var remirrorAttempts = 0
    /// Phone runs that have finished, so a late frame doesn't bring one back.
    @ObservationIgnored private var endedMirrorRuns: Set<UUID> = []

    @ObservationIgnored private var engine: RunEngine?
    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var routeBuilder: HKWorkoutRouteBuilder?
    @ObservationIgnored private var routePoints = 0
    @ObservationIgnored private var workoutId: UUID?
    @ObservationIgnored private let locationManager = CLLocationManager()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let speech = AVSpeechSynthesizer()

    /// Shown for a few seconds after a gesture or button skips, laps or pauses.
    struct UndoBanner: Equatable {
        enum Kind: Equatable { case step, lap, pause }
        var id = UUID()
        var kind: Kind
        var text: String
    }
    private(set) var undoBanner: UndoBanner?

    /// What double tap and the crown do (set on the iPhone).
    var controls: WatchControlSettings { WatchStore.shared.plan.controls ?? .standard }

    /// "Next step" or "Lap", whichever the next-or-lap gesture would do right now.
    var nextOrLapLabel: String { willSkipStep ? "Next step" : "Lap" }

    private var willSkipStep: Bool {
        if isMirroring { return mirrorIsStructured && snapshot?.isStructureComplete == false && snapshot?.segment != nil }
        return engine?.hasStepToSkip ?? false
    }

    var units: UnitSystem { mirrorUnits ?? WatchStore.shared.plan.units }
    var isPaused: Bool { snapshot?.isPaused ?? false }
    var isMirroring: Bool { mode == .mirroring }
    /// Showing a gym session from the phone (a strength workout, for heart rate).
    private(set) var isGym = false
    /// The phone's gym session right now.
    private(set) var gymFrame: GymMirrorFrame?
    // MARK: Treadmill

    /// Chosen before a run: on a treadmill (indoor workout, distance from the watch's motion
    /// sensors, no GPS).
    var treadmill = UserDefaults.standard.bool(forKey: "watch.treadmill") {
        didSet { UserDefaults.standard.set(treadmill, forKey: "watch.treadmill") }
    }
    /// This run is on a treadmill (the watch's own run, or a phone's treadmill run shown here).
    private(set) var isTreadmillRun = false
    /// The speed to set for this step's target pace, km/h.
    var treadmillTargetKmh: Double? { isTreadmillRun ? snapshot?.segment?.targetPace?.treadmillKilometresPerHour : nil }

    /// The watch's distance so far (Health's running distance for this workout).
    private func receiveIndoorDistance(_ meters: Double) {
        guard isTreadmillRun, phase == .running else { return }
        if isMirroring {
            sendToPhone(.distance(meters: meters, at: Date()))
            return
        }
        guard var engine else { return }
        let events = engine.addIndoorDistance(totalMeters: meters, at: Date())
        self.engine = engine
        handle(events)
        snapshot = engine.snapshot()
    }

    /// Showing a functional workout (circuit / Hyrox) from the phone.
    private(set) var isFunctional = false
    /// The phone's functional workout right now.
    private(set) var functionalFrame: FunctionalMirrorFrame?
    @ObservationIgnored private var pendingFunctionalCommandAt: Date?
    /// The watch's own latest heart rate (shown on the gym screen).
    private(set) var liveHeartRate: Double?
    /// Heart-rate history, cadence, climb and calories for custom screens.
    let extras = RunExtras()
    /// The run has steps (so the rep page is shown).
    /// Everything a custom screen can show, right now.
    var metricInputs: WatchMetricInputs {
        WatchMetricInputs(snapshot: snapshot, structure: option?.structure, units: units,
                          heartRateSamples: extras.heartRateSamples, zones: WatchStore.shared.plan.heartRateZones,
                          cadence: extras.cadence, elevationGainMeters: extras.elevationGainMeters,
                          calories: extras.calories, now: Date())
    }

    var isStructured: Bool { isMirroring ? mirrorIsStructured : option?.structure != nil }

    // MARK: Permission

    /// Asks for Health access only when something hasn't been decided yet (the same list the
    /// iPhone asks for, so allowing it once on the phone covers the watch too).
    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKQuantityType(.distanceWalkingRunning),
                                        HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
                                       HKQuantityType(.activeEnergyBurned), HKObjectType.workoutType()]
        let status = try? await healthStore.statusForAuthorizationRequest(toShare: share, read: read)
        if status == .shouldRequest {
            try? await healthStore.requestAuthorization(toShare: share, read: read)
        }
        if locationManager.authorizationStatus == .notDetermined { locationManager.requestWhenInUseAuthorization() }
    }

    // MARK: Lifecycle

    func start(_ option: WatchRunOption) async {
        guard phase == .idle || phase == .finished else { return }
        reset()
        phase = .starting
        self.option = option
        await requestAuthorization()

        let plan = WatchStore.shared.plan
        var coaching = plan.coaching
        coaching.units = plan.units
        coaching.autoAdvanceSteps = controls.movesToNextStepAutomatically
        var engine = RunEngine(structure: option.structure, config: coaching)
        isTreadmillRun = treadmill

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = treadmill ? .indoor : .outdoor
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            routeBuilder = HKWorkoutRouteBuilder(healthStore: healthStore, device: nil)

            let start = Date()
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            startedAt = start
            let events = engine.start(at: start)
            self.engine = engine
            extras.onSteps = { [weak self] steps, at in self?.engine?.addSteps(total: steps, at: at) }
            extras.onStepDistance = { [weak self] meters, at in
                // Outdoors only: fills in distance while GPS has no fix (e.g. at the start).
                guard let self, !self.isTreadmillRun, var engine = self.engine else { return }
                let events = engine.addStepDistance(totalMeters: meters, at: at)
                self.engine = engine
                self.handle(events)
            }
            extras.start(at: start)
            handle(events)
        } catch {
            errorText = "Couldn't start the workout: \(error.localizedDescription)"
            phase = .idle
            return
        }

        if !isTreadmillRun { startLocation() }
        configureSpeech()
        phase = .running
        WKInterfaceDevice.current().play(.start)
        snapshot = self.engine?.snapshot()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func togglePause() {
        if isMirroring {
            guard phase == .running, snapshot != nil else { return }
            sendToPhone(.command(isPaused ? .resume : .pause))
            // Show it straight away; the phone's next frame confirms it.
            snapshot?.isPaused.toggle()
            WKInterfaceDevice.current().play(isPaused ? .stop : .start)
            return
        }
        guard phase == .running, var engine else { return }
        let now = Date()
        if engine.snapshot().isPaused {
            engine.resume(at: now)
            session?.resume()
            WKInterfaceDevice.current().play(.start)
        } else {
            engine.pause(at: now)
            session?.pause()
            WKInterfaceDevice.current().play(.stop)
        }
        self.engine = engine
        snapshot = engine.snapshot()
    }

    func skipStep() {
        if isMirroring {
            sendToPhone(.command(.skipStep))
            return
        }
        guard phase == .running, var engine else { return }
        let events = engine.skipSegment(at: Date())
        self.engine = engine
        handle(events)
        snapshot = engine.snapshot()
    }

    // MARK: Extra rest

    /// In a recovery step: "+30 s" gives more rest.
    var canAddRest: Bool {
        guard phase == .running else { return false }
        if isMirroring { return snapshot?.segment?.kind == .recovery && snapshot?.isWaitingForNextStep != true }
        return engine?.canAddRest ?? false
    }

    func addRest() {
        guard canAddRest else { return }
        if isMirroring {
            sendToPhone(.command(.addRest))
        } else if var engine {
            guard engine.addRest(seconds: 30, at: Date()) else { return }
            self.engine = engine
            snapshot = engine.snapshot()
            if voiceEnabled { speak("30 seconds more rest.") }
        }
        WKInterfaceDevice.current().play(.click)
    }

    // MARK: Gestures (double tap, crown) and undo

    /// Runs a gesture's action. Skips, laps and pauses can be undone for a few seconds.
    func perform(_ action: WatchControlSettings.Action) {
        guard phase == .running else { return }
        if isGym {
            if action != .off { gymPrimary() }
            return
        }
        if isFunctional {
            if action != .off { functionalNext() }
            return
        }
        switch action {
        case .off: return
        case .pauseResume:
            togglePause()
            showUndo(UndoBanner(kind: .pause, text: isPaused ? "Paused" : "Resumed"))
        case .nextOrLap:
            nextOrLap()
        }
    }

    /// Skips to the next step, or marks a lap when there are no steps left.
    func nextOrLap() {
        guard phase == .running else { return }
        if willSkipStep {
            let next = snapshot?.nextSegment.map { $0.label ?? $0.kind.displayName }
            skipStep()
            if isMirroring { WKInterfaceDevice.current().play(.notification) }
            showUndo(UndoBanner(kind: .step, text: next.map { "Skipped to \($0)" } ?? "Skipped"))
        } else {
            markLap()
        }
    }

    private func markLap() {
        let number: Int
        if isMirroring {
            number = snapshot?.lapNumber ?? 1
            sendToPhone(.command(.lap))
            showUndo(UndoBanner(kind: .lap, text: "Lap \(number)"))
        } else {
            guard var engine else { return }
            let lap = engine.markLap(at: Date())
            self.engine = engine
            snapshot = engine.snapshot()
            if voiceEnabled { speak(Announcer.lap(lap, units: units)) }
            showUndo(UndoBanner(kind: .lap, text: "Lap \(lap.index) · \(Units.formatMinutesSeconds(lap.durationSeconds))"))
        }
        WKInterfaceDevice.current().play(.success)
    }

    func undo() {
        guard let banner = undoBanner, phase == .running else { return }
        undoBanner = nil
        switch banner.kind {
        case .pause:
            togglePause()
        case .step, .lap:
            if isMirroring {
                sendToPhone(.command(.undo))
            } else if var engine {
                guard engine.undoLastControl(at: Date()) else { return }
                self.engine = engine
                snapshot = engine.snapshot()
                if voiceEnabled { speak(Announcer.undone) }
            }
        }
        WKInterfaceDevice.current().play(.retry)
    }

    private func showUndo(_ banner: UndoBanner) {
        undoBanner = banner
        let id = banner.id
        let seconds = controls.undoSeconds
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if self?.undoBanner?.id == id { self?.undoBanner = nil }
        }
    }

    /// Stops recording and saves the workout to Apple Health; then the summary shows.
    func end() async {
        if isMirroring {
            await endMirroredRun()
            return
        }
        guard phase == .running, let engine else { return }
        timer?.invalidate()
        timer = nil
        locationManager.stopUpdatingLocation()
        speech.stopSpeaking(at: .immediate)
        let end = Date()
        finishedAt = end
        summary = engine.summary()
        session?.end()
        if let builder {
            try? await builder.endCollection(at: end)
            if let workout = try? await builder.finishWorkout() {
                workoutId = workout.uuid
                if routePoints > 1, let routeBuilder {
                    _ = try? await routeBuilder.finishRoute(with: workout, metadata: nil)
                }
            }
        }
        WKInterfaceDevice.current().play(.success)
        phase = .finished
    }

    /// Sends the run to the phone with the effort rating, then goes back to the list.
    func save(effort: Double, treadmillMeters: Double? = nil) {
        guard let option, var summary, let startedAt else { return }
        if let treadmillMeters { summary = summary.correctedDistance(to: treadmillMeters, units: units) }
        let result = WatchRunResult(option: option, startedAt: startedAt, finishedAt: finishedAt ?? Date(), summary: summary,
                                    effort: effort, healthKitWorkoutId: workoutId, isTreadmill: isTreadmillRun ? true : nil)
        WatchStore.shared.send(result.thinned())
        reset()
    }

    /// Throws the run away (also removes it from Apple Health if it was saved).
    func discard() {
        if let workoutId {
            let predicate = HKQuery.predicateForObject(with: workoutId)
            healthStore.deleteObjects(of: HKObjectType.workoutType(), predicate: predicate) { _, _, _ in }
        }
        if phase == .running {
            timer?.invalidate()
            locationManager.stopUpdatingLocation()
            session?.end()
            builder?.discardWorkout()
        }
        reset()
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        engine = nil
        session = nil
        builder = nil
        routeBuilder = nil
        routePoints = 0
        workoutId = nil
        snapshot = nil
        summary = nil
        option = nil
        mode = .standalone
        isPhoneLinkStale = false
        notice = nil
        phoneWrapUp = nil
        pendingWrapUp = nil
        mirrorIsStructured = false
        mirrorIsReady = false
        mirrorGPSReady = false
        mirrorUnits = nil
        mirrorRunId = nil
        isGym = false
        gymFrame = nil
        isFunctional = false
        functionalFrame = nil
        isTreadmillRun = false
        pendingFunctionalCommandAt = nil
        trackSuggestedHere = false
        trackDismissed = false
        dismissedPhoneSuggestion = false
        liveHeartRate = nil
        extras.reset()
        lastFrameAt = nil
        startedAt = nil
        finishedAt = nil
        lastMessage = nil
        errorText = nil
        undoBanner = nil
        phase = .idle
    }

    // MARK: Engine

    private func tick() {
        guard phase == .running, var engine else { return }
        let events = engine.tick(at: Date())
        self.engine = engine
        handle(events)
        snapshot = engine.snapshot()
        checkForTrack()
    }

    // MARK: Track mode

    /// The GPS looks like a running track: offer track mode (a run on the watch). On a phone
    /// run the phone decides and its frame says so.
    private(set) var trackSuggestedHere = false
    @ObservationIgnored private var trackDismissed = false
    @ObservationIgnored private var lastTrackCheck = Date.distantPast
    @ObservationIgnored private var dismissedPhoneSuggestion = false

    var showsTrackSuggestion: Bool {
        if isMirroring { return snapshot?.isTrackSuggested == true && !dismissedPhoneSuggestion }
        return trackSuggestedHere
    }

    var isTrackModeOn: Bool { snapshot?.trackLane != nil || snapshot?.isFindingTrack == true }

    private func checkForTrack() {
        guard !isMirroring, !trackDismissed, !trackSuggestedHere, let engine, !engine.isTrackModeOn,
              Date().timeIntervalSince(lastTrackCheck) >= 15 else { return }
        lastTrackCheck = Date()
        if engine.looksLikeTrack() {
            trackSuggestedHere = true
            Self.goBuzz()
            if voiceEnabled { speak("Looks like you're on a running track. Turn on track mode for accurate distance.") }
        }
    }

    func useTrack(lane: Int) {
        trackSuggestedHere = false
        if isMirroring {
            sendToPhone(.command(.useTrack))
            dismissedPhoneSuggestion = true
            return
        }
        guard var engine else { return }
        engine.useTrack(lane: lane)
        self.engine = engine
        snapshot = engine.snapshot()
        WKInterfaceDevice.current().play(.success)
    }

    func stopTrack() {
        if isMirroring { sendToPhone(.command(.stopTrack)); return }
        guard var engine else { return }
        engine.stopTrack()
        trackDismissed = true
        self.engine = engine
        snapshot = engine.snapshot()
    }

    func dismissTrackSuggestion() {
        trackSuggestedHere = false
        trackDismissed = true
        dismissedPhoneSuggestion = true
    }

    private func receive(_ samples: [LocationSample]) {
        guard phase == .running, var engine else { return }
        var events: [RunEvent] = []
        for sample in samples { events += engine.addLocation(sample) }
        self.engine = engine
        handle(events)
        snapshot = engine.snapshot()
    }

    private func receiveHeartRate(_ bpm: Double, at date: Date) {
        if phase == .running { extras.addHeartRate(bpm, at: date) }
        if isMirroring {
            guard phase == .running else { return }
            liveHeartRate = bpm
            sendToPhone(.heartRate(bpm: bpm, at: date))
            return
        }
        guard phase == .running, var engine else { return }
        engine.addHeartRate(bpm, at: date)
        self.engine = engine
    }

    private func handle(_ events: [RunEvent]) {
        for event in events {
            if !event.announcement.isEmpty { lastMessage = event.announcement }
            let device = WKInterfaceDevice.current()
            switch event {
            case .paceCue(let cue):
                // Up = speed up, down = ease off.
                device.play(cue.direction == .tooSlow ? .directionUp : .directionDown)
            case .segmentStarted(_, let segment, _):
                // A rep starting (end of recovery) gets a strong double buzz, so it's felt without audio.
                if segment.kind == .work { Self.goBuzz() } else { device.play(.notification) }
                if isTreadmillRun, voiceEnabled, let target = segment.targetPace {
                    speak("Treadmill to \(TreadmillSpeed.spoken(kilometresPerHour: target.treadmillKilometresPerHour, units: units)).")
                }
            case .stepEnded:
                // Waiting for Next step: two taps.
                Self.stepDoneBuzz()
            case .split:
                device.play(.click)
            case .workoutComplete:
                device.play(.success)
            }
            if voiceEnabled { speak(event.announcement) }
        }
    }

    /// Two strong taps: go.
    static func goBuzz() {
        let device = WKInterfaceDevice.current()
        device.play(.start)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            device.play(.start)
        }
    }

    /// A step is done and waiting for Next step.
    private static func stepDoneBuzz() {
        let device = WKInterfaceDevice.current()
        device.play(.notification)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            device.play(.notification)
        }
    }

    // MARK: Mirroring a run from the iPhone

    /// The phone has opened the app for a run it's recording.
    func startMirroring(configuration: HKWorkoutConfiguration) async {
        // A finished watch run still on its summary screen is saved (with its usual effort) so
        // it isn't lost, then the phone's run takes over.
        if phase == .finished { save(effort: option?.typicalEffort ?? 5) }
        // A run already going on the watch carries on; the phone's run just isn't shown.
        guard phase == .idle else { return }
        reset()
        mode = .mirroring
        isGym = configuration.activityType == .traditionalStrengthTraining
        isFunctional = configuration.activityType == .functionalStrengthTraining
        isTreadmillRun = configuration.activityType == .running && configuration.locationType == .indoor
        phase = .running
        option = WatchRunOption(id: UUID(), source: .free,
                                title: isGym ? "Gym on iPhone" : (isFunctional ? "Workout on iPhone" : "Run on iPhone"))
        let start = Date()
        startedAt = start
        extras.onSteps = nil
        extras.onStepDistance = nil
        extras.start(at: start)
        lastFrameAt = start
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.mirrorTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        await requestAuthorization()
        guard isMirroring else { return }
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            // The direct link to the phone. If it fails, messages go through WatchConnectivity.
            session.startMirroringToCompanionDevice { _, _ in }
        } catch {
            // Without a workout session there's no live heart rate, but the run still shows.
        }
        WKInterfaceDevice.current().play(.start)
    }

    /// A message from the phone (through either link).
    func receiveFromPhone(_ data: Data) {
        guard let message = MirrorMessage.decode(data) else { return }
        switch message {
        case .frame(let frame):
            receive(frame)
        case .ended(let runId, let saved):
            if let runId { endedMirrorRuns.insert(runId) }
            guard isMirroring, runId == nil || runId == mirrorRunId || mirrorRunId == nil else { return }
            let what = isGym ? "Gym session" : (isFunctional ? "Workout" : "Run")
            let wrapUp = saved && !isGym && !isFunctional ? pendingWrapUp : nil
            Task { await finishMirroring(notice: saved ? "\(what) finished on your iPhone." : "\(what) discarded on your iPhone.",
                                         wrapUp: wrapUp) }
        case .wrapUp(let wrapUp):
            guard isMirroring, wrapUp.runId == nil || wrapUp.runId == mirrorRunId || mirrorRunId == nil else { return }
            pendingWrapUp = wrapUp
        case .gymFrame(let frame):
            receiveGym(frame)
        case .functionalFrame(let frame):
            receiveFunctional(frame)
        case .command, .heartRate, .distance:
            break
        }
    }

    private func receiveGym(_ frame: GymMirrorFrame) {
        guard !endedMirrorRuns.contains(frame.sessionId) else { return }
        guard isMirroring else {
            // The phone's gym session is on and the app is open but wasn't woken for it: join in.
            guard phase == .idle || phase == .finished, frame.isFresh(at: Date()) || isLookingForPhoneWorkout else { return }
            isLookingForPhoneWorkout = false
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .traditionalStrengthTraining
            configuration.locationType = .indoor
            Task { await startMirroring(configuration: configuration) }
            return
        }
        guard isGym else { return }
        let device = WKInterfaceDevice.current()
        // Rest over (the phone's guide time): a tap to say the next set can start.
        if let old = gymFrame?.restEndsAt, old > Date(), frame.restEndsAt == nil, frame.setStartedAt == nil {
            device.play(.notification)
        }
        mirrorRunId = frame.sessionId
        lastFrameAt = Date()
        isPhoneLinkStale = false
        pendingGymCommandAt = nil
        gymFrame = frame
        if option?.title != frame.title {
            option = WatchRunOption(id: frame.sessionId, source: .free, title: frame.title)
        }
    }

    private func receiveFunctional(_ frame: FunctionalMirrorFrame) {
        guard !endedMirrorRuns.contains(frame.sessionId) else { return }
        guard isMirroring else {
            // The phone's workout is on and the app is open but wasn't woken for it: join in.
            guard phase == .idle || phase == .finished, frame.isFresh(at: Date()) || isLookingForPhoneWorkout else { return }
            isLookingForPhoneWorkout = false
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .functionalStrengthTraining
            configuration.locationType = .indoor
            Task { await startMirroring(configuration: configuration) }
            return
        }
        guard isFunctional else { return }
        mirrorRunId = frame.sessionId
        lastFrameAt = Date()
        isPhoneLinkStale = false
        pendingFunctionalCommandAt = nil
        mirrorUnits = frame.units
        functionalFrame = frame
        if option?.title != frame.title {
            option = WatchRunOption(id: frame.sessionId, source: .free, title: frame.title)
        }
        let device = WKInterfaceDevice.current()
        for alert in frame.alerts {
            switch alert {
            case .speedUp: device.play(.directionUp)
            case .easeOff: device.play(.directionDown)
            case .newStep: Self.goBuzz()
            case .split: device.play(.click)
            case .complete: device.play(.success)
            }
        }
    }

    /// Next station (button, double tap or the crown).
    func functionalNext() {
        guard isFunctional, let frame = functionalFrame, !frame.isFinished, !frame.nextDisabled else { return }
        sendToPhone(.command(.next))
        pendingFunctionalCommandAt = Date()
        WKInterfaceDevice.current().play(.success)
    }

    func functionalUndo() {
        guard isFunctional, functionalFrame?.canUndo == true else { return }
        sendToPhone(.command(.undo))
        pendingFunctionalCommandAt = Date()
        WKInterfaceDevice.current().play(.retry)
    }

    /// "Join iPhone workout": the watch app was closed during a session on the phone. Ask the
    /// phone for its session; a reply opens it here again (with heart rate).
    /// Getting ready: starts the phone's run (crown or Start). Shown as started straight away;
    /// the phone's next frame confirms it.
    func startPhoneRun() {
        guard isMirroring, mirrorIsReady else { return }
        sendToPhone(.command(.start))
        mirrorIsReady = false
        // The crown beeps by itself; this is the strong "go" buzz for both.
        Self.goBuzz()
    }

    func joinPhoneWorkout() {
        guard !isMirroring else { return }
        isLookingForPhoneWorkout = true
        notice = nil
        WatchStore.shared.sendMessage(MirrorMessage.command(.sync).encoded())
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            if self.isLookingForPhoneWorkout && !self.isMirroring {
                self.isLookingForPhoneWorkout = false
                self.notice = "No workout found on your iPhone. Open Kinetix there and start or open your session."
            }
        }
    }

    /// Start set / Finish set from the watch (button, double tap or crown).
    func gymPrimary() {
        guard isGym, var frame = gymFrame, !frame.isComplete else { return }
        let starting = frame.setStartedAt == nil
        sendToPhone(.command(starting ? .startSet : .finishSet))
        pendingGymCommandAt = Date()
        // Show it straight away; the phone's next update confirms it.
        frame.setStartedAt = starting ? Date() : nil
        if starting { frame.restEndsAt = nil }
        gymFrame = frame
        WKInterfaceDevice.current().play(starting ? .start : .success)
    }

    private func receive(_ frame: MirrorFrame) {
        guard !endedMirrorRuns.contains(frame.runId) else { return }
        guard isMirroring else {
            // The phone is recording and the app is open but wasn't woken for it: join in.
            guard phase == .idle || phase == .finished, frame.isFresh(at: Date()) || isLookingForPhoneWorkout else { return }
            isLookingForPhoneWorkout = false
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .running
            configuration.locationType = .outdoor
            Task { await startMirroring(configuration: configuration) }
            return
        }
        mirrorRunId = frame.runId
        lastFrameAt = Date()
        isPhoneLinkStale = false
        snapshot = frame.snapshot
        mirrorIsStructured = frame.isStructured
        mirrorIsReady = frame.isReady == true
        mirrorGPSReady = frame.gpsReady == true
        mirrorUnits = frame.units
        if option?.title != frame.title {
            option = WatchRunOption(id: frame.runId, source: .free, title: frame.title)
        }
        let device = WKInterfaceDevice.current()
        for alert in frame.alerts {
            switch alert {
            case .speedUp: device.play(.directionUp)
            case .easeOff: device.play(.directionDown)
            case .newStep:
                if frame.snapshot.segment?.kind == .work { Self.goBuzz() } else { device.play(.notification) }
            case .split: device.play(.click)
            case .complete: device.play(.success)
            }
        }
    }

    private func mirrorTick() {
        guard isMirroring, let lastFrameAt else { return }
        let silence = Date().timeIntervalSince(lastFrameAt)
        // A gym session: the phone often sits locked on a bench and goes quiet, which is fine.
        // Only say it's lost when a Start/Finish set hasn't been confirmed, or after a long time.
        if isGym || isFunctional {
            let pending = isGym ? pendingGymCommandAt : pendingFunctionalCommandAt
            let unconfirmed = pending.map { Date().timeIntervalSince($0) > 12 } ?? false
            isPhoneLinkStale = unconfirmed || silence > (isGym ? 180 : 30)
        } else {
            isPhoneLinkStale = silence > 15
        }
        // Quiet for a while: ask the phone to send the latest again (every 8 seconds).
        if silence > 8, Date().timeIntervalSince(lastSyncAsk) > 8 {
            lastSyncAsk = Date()
            sendToPhone(.command(.sync))
        }
        // The phone has gone quiet for a long time (its app was closed): stop showing the run.
        // A gym session keeps going (and keeps heart rate) for longer: lifting can be quiet.
        if silence > (isGym || isFunctional ? 3 * 3600 : 600) {
            Task { await finishMirroring(notice: isGym ? "Lost touch with your iPhone. Check your gym session there."
                                                      : "Lost touch with your iPhone. Check the run there.") }
        }
    }

    /// End pressed on the watch: the phone finishes the run and asks how hard it was.
    private func endMirroredRun() async {
        guard isMirroring else { return }
        if isGym || isFunctional {
            await finishMirroring(notice: isGym ? "Stopped showing your gym session. Carry on on your iPhone."
                                                : "Stopped showing your workout. Carry on on your iPhone.")
            return
        }
        if isPhoneLinkStale {
            await finishMirroring(notice: "Stopped showing the run. Your iPhone may still be recording it.")
            return
        }
        sendToPhone(.command(.end))
        // The phone answers with "ended"; if it doesn't, stop anyway.
        let runId = mirrorRunId
        try? await Task.sleep(for: .seconds(8))
        if isMirroring, mirrorRunId == runId {
            await finishMirroring(notice: "Stopped showing the run. Finish it on your iPhone.")
        }
    }

    /// Stops the watch's side of a mirrored run. The phone saves the run, so the watch's own
    /// copy of the workout is thrown away (no duplicate in Apple Health).
    private func finishMirroring(notice: String, wrapUp: RunWrapUp? = nil) async {
        guard isMirroring else { return }
        if let mirrorRunId { endedMirrorRuns.insert(mirrorRunId) }
        timer?.invalidate()
        timer = nil
        session?.end()
        builder?.discardWorkout()
        reset()
        self.notice = notice
        phoneWrapUp = wrapUp
        WKInterfaceDevice.current().play(.success)
    }

    func clearNotice() { notice = nil }

    /// Done on the phone run's summary.
    func clearWrapUp() {
        phoneWrapUp = nil
        notice = nil
    }

    /// The direct link to the phone dropped mid-workout: try again a few times, waiting a
    /// little longer each time (messages use WatchConnectivity meanwhile).
    private func reconnectToPhone() {
        guard let session, session.state == .running || session.state == .paused, remirrorAttempts < 6 else { return }
        remirrorAttempts += 1
        let wait = Double(remirrorAttempts) * 5
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            guard let session = self.session, session.state == .running || session.state == .paused else { return }
            session.startMirroringToCompanionDevice { success, _ in
                Task { @MainActor in
                    if success {
                        self.remirrorAttempts = 0
                        self.sendToPhone(.command(.sync))
                    } else {
                        self.reconnectToPhone()
                    }
                }
            }
        }
    }

    private func sendToPhone(_ message: MirrorMessage) {
        let data = message.encoded()
        guard let session else {
            WatchStore.shared.sendMessage(data)
            return
        }
        session.sendToRemoteWorkoutSession(data: data) { success, _ in
            guard !success else { return }
            Task { @MainActor in WatchStore.shared.sendMessage(data) }
        }
    }

    // MARK: Voice

    private func configureSpeech() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt)
    }

    private func speak(_ text: String) {
        guard !text.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        speech.speak(utterance)
    }

    // MARK: Location

    private func startLocation() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.activityType = .fitness
        locationManager.distanceFilter = kCLDistanceFilterNone
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if modes.contains("location") { locationManager.allowsBackgroundLocationUpdates = true }
        locationManager.startUpdatingLocation()
    }

    fileprivate func addRoute(_ locations: [CLLocation]) {
        guard let routeBuilder, !locations.isEmpty, !isPaused else { return }
        routePoints += locations.count
        routeBuilder.insertRouteData(locations) { _, _ in }
    }
}

// MARK: - Delegates

extension RunWorkoutManager: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let usable = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        let samples = usable.map {
            LocationSample(timestamp: $0.timestamp, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                           horizontalAccuracy: $0.horizontalAccuracy, speed: $0.speed,
                           altitude: $0.verticalAccuracy > 0 ? $0.altitude : nil)
        }
        Task { @MainActor in
            self.addRoute(usable)
            self.extras.addLocations(usable)
            self.receive(samples)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

extension RunWorkoutManager: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.errorText = message }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in data.forEach(self.receiveFromPhone) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        // Messages carry on through WatchConnectivity meanwhile; try to bring the direct link back.
        Task { @MainActor in self.reconnectToPhone() }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let distance = HKQuantityType(.distanceWalkingRunning)
        if collectedTypes.contains(distance), let total = workoutBuilder.statistics(for: distance)?.sumQuantity() {
            let meters = total.doubleValue(for: .meter())
            Task { @MainActor in self.receiveIndoorDistance(meters) }
        }
        let energy = HKQuantityType(.activeEnergyBurned)
        if collectedTypes.contains(energy), let total = workoutBuilder.statistics(for: energy)?.sumQuantity() {
            let kcal = total.doubleValue(for: .kilocalorie())
            Task { @MainActor in self.extras.setCalories(kcal) }
        }
        let heartRate = HKQuantityType(.heartRate)
        guard collectedTypes.contains(heartRate),
              let quantity = workoutBuilder.statistics(for: heartRate)?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        Task { @MainActor in self.receiveHeartRate(bpm, at: Date()) }
    }
}
