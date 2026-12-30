import SwiftUI
import WatchKit
import TrainingEngine

/// During a run: controls (swipe right), the main page and, for structured runs, the whole
/// run (swipe left). Structured runs open on the current step: for reps, pace against its
/// target and how much is left; for recoveries, the countdown. Free runs open on the
/// runner's first screen. Turn the crown forward for next step or lap, back to pause.
struct RunLiveView: View {
    @State private var workout = RunWorkoutManager.shared
    @State private var page = 1
    @State private var confirmEnd = false
    @Environment(\.isLuminanceReduced) private var wristDown

    private var format: DisplayFormat { DisplayFormat(units: workout.units) }
    private var isStructured: Bool { workout.isStructured }

    /// Room at the bottom of each page for the page dots.
    private static let dotsRoom: CGFloat = 12

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                controls.tag(0)
                if showsRepPage {
                    repPage.tag(1)
                }
                ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                    customPage(screen).tag(index + (showsRepPage ? 2 : 1))
                }
                splitsPage.tag(100)
            }
            .tabViewStyle(.page)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { doubleTapButton }
            }
        }
        .modifier(CrownGesture(settings: workout.controls,
                               isEnabled: workout.phase == .running,
                               symbol: crownSymbol,
                               tint: { $0 == .forward ? WatchColor.run : WatchColor.warning },
                               action: { direction in
                                   workout.perform(direction == .forward ? .nextOrLap : .pauseResume)
                               }))
        .overlay(alignment: .bottom) { undoBanner }
        .overlay(alignment: .bottom) {
            // Without a rep page, the "step done" button floats over the current page.
            if !showsRepPage { nextStepButton.padding(.bottom, Self.dotsRoom) }
        }
        .onChange(of: workout.snapshot?.isWaitingForNextStep) { _, waiting in
            // A step is done and waiting: bring the step page (with its Start button) forward.
            if waiting == true, showsRepPage { page = 1 }
        }
        .sheet(isPresented: Binding(get: { workout.showsTrackSuggestion }, set: { if !$0 { workout.dismissTrackSuggestion() } })) {
            TrackSuggestionView(isMirroring: workout.isMirroring) { lane in
                workout.useTrack(lane: lane)
            } onDismiss: {
                workout.dismissTrackSuggestion()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: workout.undoBanner)
        .confirmationDialog(workout.isMirroring ? "Finish this run?" : "End this run?", isPresented: $confirmEnd) {
            Button(workout.isMirroring ? "Finish run" : "End run") { Task { await workout.end() } }
            Button("Keep going", role: .cancel) {}
        }
    }

    // MARK: Crown and double tap

    private func crownSymbol(_ direction: CrownDirection) -> String? {
        switch direction {
        case .forward: return workout.nextOrLapLabel == "Lap" ? "flag.fill" : "forward.end.fill"
        case .back: return workout.isPaused ? "play.fill" : "pause.fill"
        }
    }

    /// Double tap (finger and thumb) presses this, in the top corner by the clock.
    @ViewBuilder
    private var doubleTapButton: some View {
        if WatchStore.supportsDoubleTap, workout.controls.doubleTap != .off {
            Button {
                workout.perform(workout.controls.doubleTap)
            } label: {
                Image(systemName: symbol(for: workout.controls.doubleTap))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(WatchColor.accent)
            }
            .doubleTapShortcut()
            .accessibilityLabel(workout.controls.doubleTap == .pauseResume ? (workout.isPaused ? "Resume" : "Pause") : workout.nextOrLapLabel)
        }
    }

    private func symbol(for action: WatchControlSettings.Action) -> String {
        switch action {
        case .off: return "circle"
        case .pauseResume: return workout.isPaused ? "play.fill" : "pause.fill"
        case .nextOrLap: return workout.nextOrLapLabel == "Lap" ? "flag.fill" : "forward.end.fill"
        }
    }

    /// The Undo banner after a skip, lap or pause.
    @ViewBuilder
    private var undoBanner: some View {
        if let banner = workout.undoBanner {
            HStack(spacing: 6) {
                Text(banner.text).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Button("Undo") { workout.undo() }
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .tint(WatchColor.accent)
                    .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.9), in: Capsule())
            .padding(.bottom, Self.dotsRoom)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Steps not moving on by themselves: the step is done, start the next one when ready.
    @ViewBuilder
    private var nextStepButton: some View {
        if workout.snapshot?.isWaitingForNextStep == true {
            let next = workout.snapshot?.nextSegment
            Button {
                workout.nextOrLap()
            } label: {
                VStack(spacing: 0) {
                    Text("STEP DONE").font(WatchFont.unit).tracking(1)
                    Text("Start \(next?.label ?? next?.kind.displayName ?? "next step")").lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .buttonStyle(WatchFilledButtonStyle(color: WatchColor.accent))
            .padding(.horizontal, 2)
            .accessibilityIdentifier("watch.startNextStep")
        }
    }

    // MARK: Pages

    /// The runner's screens from their phone (the standard set if none are on).
    private var screens: [WatchScreen] {
        let enabled = (WatchStore.shared.plan.screens ?? .standard).enabledScreens
        return enabled.isEmpty ? Array(WatchScreenSettings.standard.enabledScreens.prefix(1)) : enabled
    }

    private var showsRepPage: Bool { isStructured && (WatchStore.shared.plan.screens?.showRepPage ?? true) }

    private func customPage(_ screen: WatchScreen) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CustomScreenView(screen: screen, input: workout.metricInputs)
            status(workout.snapshot)
        }
        .padding(.bottom, Self.dotsRoom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Splits

    /// Every finished rep (time, pace and its target) on a structured run; kilometre or mile
    /// splits otherwise. Always the last page.
    private var splitsPage: some View {
        let snapshot = workout.snapshot
        let reps = (snapshot?.recentParts ?? []).filter { $0.segment.kind == .work }
        let splits = snapshot?.recentSplits ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                WatchOverline(reps.isEmpty ? "Splits" : "Reps", color: WatchColor.accent, font: WatchFont.heading)
                if !reps.isEmpty {
                    splitHeader(third: "Target")
                    ForEach(Array(reps.enumerated()), id: \.offset) { number, rep in
                        splitRow(label: "\(number + 1)",
                                 time: Units.formatMinutesSeconds(rep.durationSeconds),
                                 pace: rep.averagePace.map { Units.formatPace($0, units: workout.units) },
                                 color: WatchColor.pace(rep.averagePace.flatMap { pace in rep.segment.targetPace?.position(of: pace) }),
                                 target: rep.segment.targetPace.map {
                                     "\(Units.formatPace($0.fastest, units: workout.units))–\(Units.formatPace($0.slowest, units: workout.units))"
                                 })
                    }
                } else if !splits.isEmpty {
                    splitHeader(third: nil)
                    ForEach(splits, id: \.index) { split in
                        splitRow(label: "\(split.index)",
                                 time: Units.formatMinutesSeconds(split.durationSeconds),
                                 pace: Units.formatPace(split.pace, units: workout.units),
                                 color: .white, target: nil)
                    }
                } else {
                    Text(isStructured ? "Your reps show here as you finish them." : "Your splits show here at each \(workout.units == .metric ? "kilometre" : "mile").")
                        .font(.caption2).foregroundStyle(WatchColor.inkSecondary)
                }
                if let segment = snapshot?.segment, !reps.isEmpty {
                    Text("NOW · \((segment.label ?? segment.kind.displayName).uppercased())")
                        .font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary).padding(.top, 2)
                }
            }
            .padding(.bottom, Self.dotsRoom)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func splitHeader(third: String?) -> some View {
        HStack(spacing: 6) {
            Text("#").frame(width: 16, alignment: .leading)
            Text("TIME").frame(maxWidth: .infinity, alignment: .leading)
            Text("PACE").frame(width: 38, alignment: .leading)
            if let third { Text(third.uppercased()).frame(width: 52, alignment: .trailing) }
        }
        .font(WatchFont.unit)
        .foregroundStyle(WatchColor.inkSecondary)
        .accessibilityHidden(true)
    }

    private func splitRow(label: String, time: String, pace: String?, color: Color, target: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary).frame(width: 16, alignment: .leading)
            Text(time).font(WatchFont.number(18)).frame(maxWidth: .infinity, alignment: .leading)
            Text(pace ?? "–").font(WatchFont.number(18)).foregroundStyle(color).frame(width: 38, alignment: .leading)
            if let target {
                Text(target).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width: 52, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Current step (main page for structured runs)

    private var repPage: some View {
        let snapshot = workout.snapshot
        return VStack(alignment: .leading, spacing: 2) {
            if let snapshot, let segment = snapshot.segment {
                if segment.kind == .recovery {
                    recoveryStep(snapshot, segment: segment)
                } else {
                    paceStep(snapshot, segment: segment)
                }
            } else {
                WatchOverline(snapshot?.isStructureComplete == true ? "Workout complete" : "Starting…",
                              color: WatchColor.accent, font: WatchFont.heading)
                paceNumber(snapshot, size: 60)
                Text("Keep running or end when you're ready.").font(.caption2).foregroundStyle(WatchColor.inkSecondary)
                Spacer(minLength: 0)
                status(snapshot)
            }
        }
        .padding(.bottom, Self.dotsRoom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    /// A rep, warm-up, cool-down or steady part: pace is the big number.
    @ViewBuilder
    private func paceStep(_ snapshot: RunSnapshot, segment: RunSegment) -> some View {
        let isWork = segment.kind == .work
        HStack(alignment: .firstTextBaseline) {
            WatchOverline(stepTitle(snapshot, segment: segment), color: isWork ? WatchColor.accent : WatchColor.run, font: WatchFont.heading)
            Spacer(minLength: 4)
            WatchOverline(format.segmentLength(segment.length), font: WatchFont.heading)
        }
        remainingLine(size: 30)
        progressBar(snapshot.segmentProgress, color: isWork ? WatchColor.accent : WatchColor.run)
        HStack(alignment: .center, spacing: 4) {
            paceNumber(snapshot, size: 64)
            if segment.targetPace == nil {
                Text(Units.paceUnitLabel(workout.units).uppercased()).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
            }
            Spacer(minLength: 2)
            if let target = segment.targetPace {
                paceStatus(snapshot.paceStatus, isGuide: segment.paceIsGuide == true)
                    .accessibilityLabel("Target \(format.paceRange(target))")
            }
        }
        if let kmh = workout.treadmillTargetKmh {
            Text("SET \(TreadmillSpeed.text(kilometresPerHour: kmh, units: workout.units).uppercased())")
                .font(WatchFont.title(16))
                .foregroundStyle(WatchColor.accent)
                .accessibilityLabel("Set the treadmill to \(TreadmillSpeed.spoken(kilometresPerHour: kmh, units: workout.units))")
        } else if let target = segment.targetPace {
            Text("TARGET \(Units.formatPace(target.fastest, units: workout.units))–\(Units.formatPace(target.slowest, units: workout.units))")
                .font(WatchFont.heading).foregroundStyle(WatchColor.inkSecondary)
        }
        Spacer(minLength: 0)
        if snapshot.isWaitingForNextStep == true {
            nextStepButton
        } else {
            status(snapshot)
            HStack(alignment: .firstTextBaseline) {
                heartRateReading(size: 24)
                Spacer(minLength: 4)
                Text(Units.formatMinutesSeconds(snapshot.elapsedSeconds)).font(WatchFont.number(24))
                    .accessibilityLabel("Total time \(Units.formatMinutesSeconds(snapshot.elapsedSeconds))")
            }
        }
    }

    /// A recovery: the countdown is the big number, with +30 s and Skip.
    @ViewBuilder
    private func recoveryStep(_ snapshot: RunSnapshot, segment: RunSegment) -> some View {
        HStack(alignment: .firstTextBaseline) {
            WatchOverline(segment.label ?? segment.kind.displayName, color: WatchColor.run, font: WatchFont.heading)
            Spacer(minLength: 4)
            if let next = snapshot.nextSegment {
                WatchOverline("Next: \(next.label ?? next.kind.displayName)", font: WatchFont.heading)
            }
        }
        remainingLine(size: 56)
        progressBar(snapshot.segmentProgress, color: WatchColor.run)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(snapshot.currentPace.map { Units.formatPace($0, units: workout.units) } ?? "–:––")
                .font(WatchFont.number(24))
            Text(Units.paceUnitLabel(workout.units).uppercased()).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
            Spacer(minLength: 4)
            heartRateReading(size: 24)
        }
        Spacer(minLength: 0)
        if snapshot.isWaitingForNextStep == true {
            nextStepButton
        } else {
            status(snapshot)
            if !wristDown {
                HStack(spacing: 6) {
                    if workout.canAddRest {
                        Button {
                            workout.addRest()
                        } label: {
                            Text("+30 s")
                        }
                        .buttonStyle(WatchFilledButtonStyle(color: WatchColor.surface2, text: WatchColor.run))
                        .accessibilityLabel("30 seconds more rest")
                    }
                    Button {
                        workout.nextOrLap()
                    } label: {
                        Label("Skip", systemImage: "forward.end.fill")
                    }
                    .buttonStyle(WatchFilledButtonStyle())
                    .accessibilityLabel("Skip the rest of this recovery")
                }
            }
        }
    }

    /// "Rep 3 of 6" for reps (when the run's steps are known), else the step's name.
    private func stepTitle(_ snapshot: RunSnapshot, segment: RunSegment) -> String {
        let name = segment.label ?? segment.kind.displayName
        guard segment.kind == .work, let segments = workout.metricInputs.structure?.segments,
              let index = snapshot.segmentIndex else { return name }
        let work = segments.indices.filter { segments[$0].kind == .work }
        guard work.count > 1, let position = work.firstIndex(of: index) else { return name }
        return "Rep \(position + 1) of \(work.count)"
    }

    /// "420 M LEFT" or "1:12 LEFT".
    private func remainingLine(size: CGFloat) -> some View {
        let reading = WatchMetric.stepRemaining.reading(workout.metricInputs)
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(reading.value).font(WatchFont.number(size)).lineLimit(1).minimumScaleFactor(0.7)
            Text(reading.unit.isEmpty ? "LEFT" : "\(reading.unit.uppercased()) LEFT")
                .font(WatchFont.heading).foregroundStyle(WatchColor.inkSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func progressBar(_ progress: Double, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(WatchColor.surface2)
                Capsule().fill(color.opacity(wristDown ? 0.5 : 1))
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 8)
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }

    private func paceNumber(_ snapshot: RunSnapshot?, size: CGFloat) -> some View {
        Text(snapshot?.currentPace.map { Units.formatPace($0, units: workout.units) } ?? "–:––")
            .font(WatchFont.number(size))
            .foregroundStyle(WatchColor.pace(snapshot?.paceStatus))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    /// "ON TARGET", "▲ SPEED UP" or "▼ EASE OFF" in words, not just a colour.
    private func paceStatus(_ status: PaceRange.Position?, isGuide: Bool) -> some View {
        let words: (String, String)
        switch (isGuide, status) {
        case (true, _): words = ("EFFORT", "GUIDE")
        case (false, .onTarget?): words = ("ON", "TARGET")
        case (false, .tooSlow?): words = ("▲ SPEED", "UP")
        case (false, .tooFast?): words = ("▼ EASE", "OFF")
        case (false, nil): words = ("", "TARGET")
        }
        let color = isGuide ? WatchColor.inkSecondary : WatchColor.pace(status)
        return VStack(alignment: .trailing, spacing: 0) {
            if !words.0.isEmpty { Text(words.0) }
            Text(words.1)
        }
        .font(WatchFont.title(16))
        .foregroundStyle(color == .white ? WatchColor.inkSecondary : color)
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
    }

    /// "168 Z4", coloured by zone.
    private func heartRateReading(size: CGFloat) -> some View {
        let reading = WatchMetric.heartRate.reading(workout.metricInputs)
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(reading.value).font(WatchFont.number(size)).foregroundStyle(WatchColor.tone(reading.tone))
            Text(reading.zone.map { "Z\($0)" } ?? "BPM").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Heart rate \(reading.value)\(reading.zone.map { ", zone \($0)" } ?? "")")
    }

    @ViewBuilder
    private func status(_ snapshot: RunSnapshot?) -> some View {
        if workout.isPhoneLinkStale {
            Label("Waiting for iPhone…", systemImage: "iphone.slash").font(.caption2).foregroundStyle(WatchColor.offPace)
        } else if workout.isPaused {
            Text("PAUSED · TURN THE CROWN BACK TO RESUME").font(WatchFont.unit).foregroundStyle(WatchColor.warning)
                .lineLimit(1).minimumScaleFactor(0.6)
        } else if snapshot?.gpsAvailable == false {
            Text("FINDING GPS…").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
        } else if let lane = snapshot?.trackLane {
            Text(String(format: "TRACK · LANE %d · %.1f LAPS", lane, snapshot?.trackLaps ?? 0))
                .font(WatchFont.unit).foregroundStyle(WatchColor.accent)
        } else if snapshot?.isFindingTrack == true {
            Text("TRACK · FINDING THE TRACK").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
        }
    }

    // MARK: Controls

    /// End and Pause first, then Next/Lap and screen Lock, then Voice and Track smaller.
    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                controlButton("End", symbol: "stop.fill", tint: WatchColor.bad) { confirmEnd = true }
                controlButton(workout.isPaused ? "Resume" : "Pause", symbol: workout.isPaused ? "play.fill" : "pause.fill",
                              tint: WatchColor.warning) {
                    workout.togglePause()
                    page = 1
                }
            }
            HStack(spacing: 6) {
                controlButton(workout.nextOrLapLabel, symbol: workout.nextOrLapLabel == "Lap" ? "flag.fill" : "forward.end.fill",
                              tint: WatchColor.run) {
                    workout.nextOrLap()
                    page = 1
                }
                controlButton("Lock", symbol: "drop.fill", tint: .white) {
                    // Water Lock: the screen ignores taps (rain, sleeves) until the crown is turned.
                    WKInterfaceDevice.current().enableWaterLock()
                }
            }
            HStack(spacing: 6) {
                if !workout.isMirroring {
                    // On a mirrored run the iPhone does the talking.
                    smallControl(workout.voiceEnabled ? "Voice on" : "Voice off",
                                 symbol: workout.voiceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill", tint: .white) {
                        workout.voiceEnabled.toggle()
                    }
                }
                smallControl(workout.isTrackModeOn ? "Track off" : "Track", symbol: "circle.dashed", tint: WatchColor.accent) {
                    if workout.isTrackModeOn { workout.stopTrack() } else { workout.useTrack(lane: 1) }
                    page = 1
                }
            }
            .frame(height: 32)
        }
        .padding(.bottom, Self.dotsRoom)
    }

    private func controlButton(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 30, height: 30)
                    .background(tint, in: Circle())
                Text(title.uppercased()).font(WatchFont.title(13)).tracking(0.8).foregroundStyle(tint).lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func smallControl(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.uppercased(), systemImage: symbol)
                .font(WatchFont.title(12))
                .tracking(0.6)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(WatchColor.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct RunFinishedView: View {
    @State private var workout = RunWorkoutManager.shared
    @State private var effort: Double = 5
    @State private var confirmDiscard = false
    /// Treadmill: what the treadmill said (starts at the watch's distance).
    @State private var treadmillMeters: Double?

    private var format: DisplayFormat { DisplayFormat(units: workout.units) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let summary = workout.summary {
                    let wrapUp = RunWrapUp(runId: nil, title: workout.option?.title ?? "Run", units: workout.units, summary: summary)
                    WrapUpTotals(wrapUp: wrapUp)
                    if WrapUpParts.shows(wrapUp) { WrapUpParts(wrapUp: wrapUp) }
                }
                if workout.isTreadmillRun, let summary = workout.summary {
                    treadmillDistance(measured: summary.distanceMeters)
                }
                WatchOverline("How hard was that?").padding(.top, 6)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int(effort))").font(WatchFont.number(40)).foregroundStyle(WatchColor.accent)
                    Text("/ 10").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
                }
                .focusable()
                .digitalCrownRotation($effort, from: 1, through: 10, by: 1, sensitivity: .low, isContinuous: false,
                                      isHapticFeedbackEnabled: true)
                .accessibilityLabel("Effort \(Int(effort)) out of 10. Turn the Digital Crown to change.")
                Text("Turn the Digital Crown").font(.caption2).foregroundStyle(WatchColor.inkSecondary)
                Button("Save") {
                    let measured = workout.summary?.distanceMeters ?? 0
                    let corrected = treadmillMeters.flatMap { abs($0 - measured) >= 5 ? $0 : nil }
                    workout.save(effort: effort, treadmillMeters: corrected)
                }
                    .buttonStyle(WatchFilledButtonStyle())
                Button("Discard", role: .destructive) { confirmDiscard = true }
                Text("Saved to Apple Health. It's added to Kinetix next time your iPhone is nearby.")
                    .font(.caption2).foregroundStyle(WatchColor.inkSecondary)
            }
        }
        .onAppear { effort = workout.option?.typicalEffort ?? 5 }
        .confirmationDialog("Discard this run?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) { workout.discard() }
            Button("Keep", role: .cancel) {}
        }
    }

    /// "Treadmill said": ± 0.1 to match the treadmill's figure; the run is corrected to it.
    private func treadmillDistance(measured: Double) -> some View {
        let step = workout.units == .metric ? 100.0 : Units.metersPerMile / 10
        let value = treadmillMeters ?? measured
        return VStack(alignment: .leading, spacing: 4) {
            WatchOverline("Treadmill said").padding(.top, 6)
            HStack {
                Button { treadmillMeters = max(step, value - step) } label: { Image(systemName: "minus") }
                    .frame(width: 40)
                Spacer()
                Text(String(format: "%.2f %@", Units.distance(meters: value, in: workout.units), Units.distanceUnitLabel(workout.units)))
                    .font(WatchFont.number(20))
                Spacer()
                Button { treadmillMeters = value + step } label: { Image(systemName: "plus") }
                    .frame(width: 40)
            }
            Text("Match the treadmill's distance: pace and splits are corrected to it.")
                .font(.caption2).foregroundStyle(WatchColor.inkSecondary)
        }
    }
}

private extension View {
    /// Makes this button the one double tap (finger and thumb) presses, on watchOS 11+.
    @ViewBuilder
    func doubleTapShortcut() -> some View {
        if #available(watchOS 11.0, *) {
            handGestureShortcut(.primaryAction)
        } else {
            self
        }
    }
}

/// "On a track?": track mode measures along your lane, so reps and laps are accurate.
struct TrackSuggestionView: View {
    let isMirroring: Bool
    let onUse: (Int) -> Void
    let onDismiss: () -> Void
    @State private var lane = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                WatchOverline("Track mode", color: WatchColor.accent)
                Text("On a track?").font(WatchFont.title(18))
                Text("Measures along your lane instead of GPS, so reps and laps are accurate.")
                    .font(.caption2).foregroundStyle(WatchColor.inkSecondary)
                if isMirroring {
                    Text("Lane 1. Change it on your iPhone.").font(.caption2).foregroundStyle(WatchColor.inkSecondary)
                } else {
                    HStack {
                        Button { lane = max(1, lane - 1) } label: { Image(systemName: "minus") }
                            .frame(width: 40)
                        Text("Lane \(lane)").font(WatchFont.number(20)).frame(maxWidth: .infinity)
                        Button { lane = min(8, lane + 1) } label: { Image(systemName: "plus") }
                            .frame(width: 40)
                    }
                }
                Button("Use track mode") { onUse(lane) }
                    .buttonStyle(WatchFilledButtonStyle(color: WatchColor.accent))
                Button("Not now") { onDismiss() }
            }
        }
    }
}

/// The phone's run is getting ready: put the phone away, then turn the crown forward or press
/// Start (double tap works too). Nothing is timed until then.
struct MirrorReadyView: View {
    @State private var workout = RunWorkoutManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WatchOverline(workout.option?.title ?? "Run", color: WatchColor.run, font: WatchFont.heading)
            Text("READY").font(WatchFont.title(34))
            Label(workout.mirrorGPSReady ? "GPS ready" : "Finding GPS…",
                  systemImage: workout.mirrorGPSReady ? "location.fill" : "location.slash")
                .font(WatchFont.heading)
                .foregroundStyle(workout.mirrorGPSReady ? WatchColor.good : WatchColor.inkSecondary)
            Text("Phone away, then turn the crown or press Start.")
                .font(.caption2)
                .foregroundStyle(WatchColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                workout.startPhoneRun()
            } label: {
                Label("Start", systemImage: "play.fill")
            }
            .buttonStyle(WatchFilledButtonStyle())
            .doubleTapShortcut()
            .accessibilityIdentifier("watch.startPhoneRun")
            if workout.isPhoneLinkStale {
                Label("Waiting for iPhone…", systemImage: "iphone.slash").font(.caption2).foregroundStyle(WatchColor.warning)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A firm turn of the crown forward starts the run (any crown setting but Off).
        .modifier(CrownGesture(settings: workout.controls,
                               isEnabled: workout.mirrorIsReady,
                               symbol: { $0 == .forward ? "play.fill" : nil },
                               tint: { _ in WatchColor.accent },
                               action: { _ in workout.startPhoneRun() }))
    }
}
