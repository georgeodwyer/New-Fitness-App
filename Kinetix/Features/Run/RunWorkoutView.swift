import SwiftUI
import MapKit
import TrainingEngine

/// The running trainer: get ready, then follow the structured run with live pace,
/// distance, time, heart rate and spoken coaching.
struct RunWorkoutView: View {
    @State private var model: RunWorkoutModel
    let onClose: () -> Void
    /// Closes the trainer down to the bar above the tabs; the run keeps going.
    var onMinimise: (() -> Void)? = nil

    @State private var showFinishConfirm = false
    @State private var showEffort = false
    @State private var showLeave = false
    @State private var saved = false
    @State private var askHeartRate = false
    /// Treadmill: "What did the treadmill say?" before the effort question.
    @State private var showTreadmillDistance = false
    /// Which number is shown big while running; tap it to switch.
    @AppStorage("run.bigNumber") private var bigNumberRaw = BigNumber.pace.rawValue

    /// The figure shown largest on the live screen.
    enum BigNumber: String, CaseIterable {
        case pace, distance, time, heartRate

        var label: String {
            switch self {
            case .pace: return "Current pace"
            case .distance: return "Distance"
            case .time: return "Time"
            case .heartRate: return "Heart rate"
            }
        }

        var next: BigNumber {
            let all = Self.allCases
            return all[(all.firstIndex(of: self)! + 1) % all.count]
        }
    }

    init(model: RunWorkoutModel, onClose: @escaping () -> Void, onMinimise: (() -> Void)? = nil) {
        _model = State(initialValue: model)
        self.onClose = onClose
        self.onMinimise = onMinimise
    }

    private var format: DisplayFormat { DisplayFormat(units: model.units) }

    var body: some View {
        Group {
            if saved, let summary = model.finalSummary {
                RunSummaryView(title: model.title, summary: summary, units: model.units, simulated: model.isSimulated, log: model.log, onDone: onClose)
            } else if model.phase == .ready {
                ready
            } else {
                running
            }
        }
        .background(KXColor.background.ignoresSafeArea())
    }

    // MARK: Ready

    private var ready: some View {
        VStack(spacing: 0) {
            header(trailing: AnyView(EmptyView()))
            ScrollView {
                VStack(alignment: .leading, spacing: KXSpacing.lg) {
                    VStack(alignment: .leading, spacing: KXSpacing.xs) {
                        Text(model.title).font(KXFont.display).foregroundStyle(KXColor.ink)
                        Text(model.planned?.summary ?? "").font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                    }
                    WorkoutHintBanner(.run)
                    treadmillChoice
                    if !model.isTreadmill { gpsStatusCard }
                    if let route = model.plannedRoute, !model.isTreadmill {
                        VStack(alignment: .leading, spacing: KXSpacing.sm) {
                            KXSectionHeader("Your route", subtitle: "\(route.name) · \(format.distance(route.distanceMeters))")
                            RouteMap(route: [], planned: route.path)
                                .frame(height: 180)
                                .clipShape(RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
                            Label("You'll hear each turn before you reach it, and a warning if you leave the route.",
                                  systemImage: "arrow.triangle.turn.up.right.diamond")
                                .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                        }
                        .kxCard()
                    }
                    if let structure = model.structure {
                        VStack(alignment: .leading, spacing: KXSpacing.sm) {
                            KXSectionHeader("Your session")
                            ForEach(Array(structure.segments.enumerated()), id: \.offset) { _, segment in
                                HStack {
                                    Circle().fill(segment.kind == .work ? KXColor.accent : KXColor.teal).frame(width: 8, height: 8)
                                        .accessibilityHidden(true)
                                    Text(segment.label ?? segment.kind.displayName).font(KXFont.callout)
                                    Text(format.segmentLength(segment.length)).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                                    Spacer()
                                    if let target = segment.targetPace {
                                        Text(format.paceRange(target)).font(KXFont.caption.monospacedDigit()).foregroundStyle(KXColor.inkSecondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .kxCard()
                    }
                    Label("Audio coaching uses your earphones and lowers your music briefly while it speaks. Your screen can lock: tracking keeps going.",
                          systemImage: "headphones")
                        .font(KXFont.caption)
                        .foregroundStyle(KXColor.inkSecondary)
                }
                .padding(KXSpacing.screenMargin)
            }
            if model.isGettingReady {
                gettingReady
            } else {
                Button(model.isTreadmill ? "Start treadmill run" : (model.hasGPSFix ? "Start run" : "Start without GPS lock")) {
                    if model.shouldAskHeartRateSource { askHeartRate = true } else { begin(nil) }
                }
                    .buttonStyle(.kx(.primary, fullWidth: true))
                    .disabled(model.needsPermission)
                    .padding(KXSpacing.screenMargin)
            }
        }
        .onAppear { model.prepare() }
        .confirmationDialog("Heart rate from?", isPresented: $askHeartRate, titleVisibility: .visible) {
            // Last time's answer first.
            if IntegrationSettings.shared.runHeartRateSource == .strap {
                Button(model.strapName) { begin(.strap) }
                Button("Apple Watch") { begin(.watch) }
            } else {
                Button("Apple Watch") { begin(.watch) }
                Button(model.strapName) { begin(.strap) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your chest strap and Apple Watch can both read heart rate. A strap is usually more accurate.")
        }
    }

    /// With a watch, the run waits for Start there (so the phone can go away first); without, it starts.
    private func begin(_ source: RunHeartRateSource?) {
        if model.canStartOnWatch { model.getReady(heartRateSource: source) } else { model.start(heartRateSource: source) }
    }

    /// Ready on the watch: put the phone away, then turn the crown or press Start there.
    private var gettingReady: some View {
        VStack(spacing: KXSpacing.md) {
            HStack(alignment: .top, spacing: KXSpacing.md) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(KXColor.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ready on your watch").font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                    Text("Phone away, then start on your watch. Or start here.")
                        .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .kxCard(.tinted)
            Button("Start here") { model.start() }
                .buttonStyle(.kx(.primary, fullWidth: true))
                .accessibilityIdentifier("run.startHere")
        }
        .padding(KXSpacing.screenMargin)
    }

    /// "On a treadmill": no GPS; distance from the set speed or the step counter.
    private var treadmillChoice: some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            Toggle(isOn: Binding(get: { model.isTreadmill }, set: { model.isTreadmill = $0 })) {
                Label("On a treadmill", systemImage: "figure.run.treadmill").font(KXFont.bodyEmphasis)
            }
            .tint(KXColor.accent)
            .accessibilityIdentifier("run.treadmill")
            if let hint = model.hillHint {
                Label(model.isTreadmill
                      ? "Hills on the treadmill: Kinetix tells you when to set the incline (\(Int(hint.incline))%) and speed (about \(TreadmillSpeed.text(kilometresPerHour: hint.kmh, units: model.units))), and when to bring it back down to \(Int(HillOnTreadmill.flatPercent))%."
                      : "No good hill nearby? Turn on treadmill: each hill becomes \(Int(hint.incline))% incline at about \(TreadmillSpeed.text(kilometresPerHour: hint.kmh, units: model.units)).",
                      systemImage: "mountain.2.fill")
                    .font(KXFont.caption)
                    .foregroundStyle(KXColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("run.hillHint")
            }
            if model.isTreadmill {
                Picker("Distance from", selection: Binding(get: { model.treadmillDistance }, set: { model.treadmillDistance = $0 })) {
                    Text("Speed I set").tag(RunWorkoutModel.TreadmillDistance.setSpeed)
                    Text("Steps").tag(RunWorkoutModel.TreadmillDistance.stepCounter)
                    Text("Bluetooth").tag(RunWorkoutModel.TreadmillDistance.bluetooth)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("run.treadmillDistance")
                if model.treadmillDistance == .bluetooth {
                    TreadmillConnectionView()
                } else {
                    Text(model.treadmillDistance == .setSpeed
                         ? "Phone on the treadmill: Kinetix tells you the speed for each step and counts from it. Use − and + if you change it."
                         : "From your Apple Watch's steps if you're wearing it, otherwise the phone's (in a pocket or on an armband). Pace targets show as the speed to set.")
                        .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("At the end you can type in the treadmill's distance and the run is corrected to it.")
                        .font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                }
            }
        }
        .kxCard()
    }

    /// Running on a treadmill: the speed, the speed to set for this step, and − / +.
    @ViewBuilder
    private var treadmillCard: some View {
        if model.usesBluetoothTreadmill {
            BluetoothTreadmillCard(model: model)
        } else if model.isTreadmill {
            VStack(alignment: .leading, spacing: KXSpacing.sm) {
                HStack {
                    KXOverline("Treadmill")
                    Spacer()
                    if let target = model.treadmillTargetKmh {
                        Text("Set to \(TreadmillSpeed.text(kilometresPerHour: target, units: model.units))"
                             + (model.treadmillInclinePercent.map { " · \(Int($0))% incline" } ?? ""))
                            .font(KXFont.captionEmphasis).foregroundStyle(KXColor.accent)
                    } else if let incline = model.treadmillInclinePercent {
                        Text("\(Int(incline))% incline").font(KXFont.captionEmphasis).foregroundStyle(KXColor.accent)
                    }
                }
                if model.treadmillDistance == .setSpeed {
                    HStack(spacing: KXSpacing.md) {
                        KXIconButton(systemImage: "minus", accessibilityLabel: "Slower", variant: .neutral, size: 44) {
                            model.changeTreadmillSpeed(by: -0.1)
                        }
                        Spacer()
                        Text(TreadmillSpeed.text(kilometresPerHour: model.treadmillSpeedKmh, units: model.units))
                            .font(KXFont.number(34, relativeTo: .title))
                            .foregroundStyle(KXColor.ink)
                        Spacer()
                        KXIconButton(systemImage: "plus", accessibilityLabel: "Faster", variant: .neutral, size: 44) {
                            model.changeTreadmillSpeed(by: 0.1)
                        }
                    }
                    Text("The speed the treadmill shows: distance and pace come from it.")
                        .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                } else {
                    Text(model.usesWatchDistance ? "Distance from your Apple Watch's steps."
                                                 : "Distance from your steps. Keep the phone in a pocket or on an armband.")
                        .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                }
            }
            .kxCard(.tinted)
        }
    }

    private var gpsStatusCard: some View {
        HStack(spacing: KXSpacing.md) {
            Image(systemName: model.isSimulated ? "point.topleft.down.to.point.bottomright.curvepath" : "location.fill")
                .foregroundStyle(model.hasGPSFix ? KXColor.success : KXColor.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: KXSpacing.xxs) {
                Text(gpsTitle).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                Text(gpsDetail).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
            Spacer()
            if model.needsPermission {
                Button("Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.kx(.secondary))
            }
        }
        .kxCard(model.hasGPSFix ? .tinted : .accent)
        .accessibilityElement(children: .combine)
    }

    private var gpsTitle: String {
        if model.isSimulated { return "Simulated GPS (\(Int(model.simulationSpeed ?? 1))× speed)" }
        if model.needsPermission { return "Location access is off" }
        return model.hasGPSFix ? "GPS ready" : "Finding GPS…"
    }

    private var gpsDetail: String {
        if model.isSimulated { return "A virtual runner loops Hyde Park, sometimes off pace so you can hear the coaching." }
        if model.needsPermission { return "Kinetix needs your location during runs to measure pace and distance. Turn it on in Settings." }
        return model.hasGPSFix ? "Accurate location found." : "Stand still outdoors for a moment for the best start."
    }

    // MARK: Running

    private var running: some View {
        VStack(spacing: 0) {
            header(trailing: AnyView(
                Text(Units.formatMinutesSeconds(model.snapshot.elapsedSeconds))
                    .font(KXFont.number(24, relativeTo: .title3))
                    .foregroundStyle(KXColor.ink)
                    .accessibilityLabel("Elapsed \(Units.formatMinutesSeconds(model.snapshot.elapsedSeconds))")
            ))
            ScrollView {
                VStack(spacing: KXSpacing.md) {
                    if model.isTreadmill {
                        treadmillCard
                    } else {
                        if let status = model.routeStatus { routeCard(status) }
                        RouteMap(route: model.route, planned: model.plannedRoute?.path ?? [], followLatest: true)
                            .frame(height: model.plannedRoute == nil ? 170 : 220)
                            .clipShape(RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
                            .overlay(alignment: .topLeading) {
                                if model.isSimulated {
                                    KXChip(text: "Simulated GPS", variant: .inverted).padding(KXSpacing.sm)
                                }
                            }
                        trackCard
                    }
                    segmentCard
                    telemetryCard
                    pacerCard
                    metronomeCard
                }
                .padding(.horizontal, KXSpacing.screenMargin)
                .padding(.bottom, KXSpacing.md)
            }
            controls
        }
        .onChange(of: model.watchEndRequests, initial: true) {
            // End pressed on the watch (perhaps while minimised): finish here, then ask how hard it was.
            guard model.phase == .running, model.watchEndRequests > model.handledWatchEndRequests else { return }
            model.handledWatchEndRequests = model.watchEndRequests
            showFinishConfirm = false
            showLeave = false
            _ = model.stop()
            if model.isTreadmill && !model.usesBluetoothTreadmill { showTreadmillDistance = true } else { showEffort = true }
        }
        .confirmationDialog("Finish this run?", isPresented: $showFinishConfirm, titleVisibility: .visible) {
            Button("Finish run") {
                _ = model.stop()
                if model.isTreadmill && !model.usesBluetoothTreadmill { showTreadmillDistance = true } else { showEffort = true }
            }
            Button("Keep running", role: .cancel) {}
        }
        .sheet(isPresented: $showTreadmillDistance) {
            Group {
                if let summary = model.finalSummary, summary.segments.filter({ $0.durationSeconds >= 20 }).count > 1 {
                    TreadmillPartsSheet(summary: summary, units: model.units) { speeds, meters in
                        if let speeds { model.correctTreadmillSpeeds(speeds) }
                        if let meters { model.correctTreadmillDistance(to: meters) }
                        showTreadmillDistance = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showEffort = true }
                    }
                    .presentationDetents([.large])
                } else {
                    TreadmillDistanceSheet(measured: model.finalSummary?.distanceMeters ?? 0, units: model.units) { meters in
                        if let meters { model.correctTreadmillDistance(to: meters) }
                        showTreadmillDistance = false
                        // Let this sheet close before the next one opens.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showEffort = true }
                    }
                    .presentationDetents([.medium])
                }
            }
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showEffort) {
            EffortSheet(title: "How hard was that run?", defaultEffort: model.typicalEffort) { effort in
                model.save(effort: effort)
                showEffort = false
                saved = true
            }
            .presentationDetents([.medium])
            .interactiveDismissDisabled()
        }
        .confirmationDialog("Leave this run?", isPresented: $showLeave, titleVisibility: .visible) {
            Button("Discard run", role: .destructive) {
                model.discard()
                // Close after the dialog has gone: iOS ignores a dismiss while the dialog is still closing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onClose() }
            }
            Button("Keep running", role: .cancel) {}
        }
    }

    /// Next direction, distance left, and an off-route warning.
    private func routeCard(_ status: RunWorkoutModel.RouteStatus) -> some View {
        HStack(spacing: KXSpacing.md) {
            Image(systemName: status.isOffRoute ? "exclamationmark.triangle.fill"
                  : status.isFinished ? "flag.checkered" : Self.directionSymbol(status.nextDirection))
                .font(.title2.weight(.semibold))
                .foregroundStyle(status.isOffRoute ? KXColor.warning : KXColor.accent)
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if status.isOffRoute {
                    Text("Off route").font(KXFont.headline).foregroundStyle(KXColor.ink)
                    Text("Head back to the line on the map.").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                } else if status.isFinished {
                    Text("Route complete").font(KXFont.headline).foregroundStyle(KXColor.ink)
                } else if let next = status.nextDirection, let distance = status.distanceToNext {
                    Text(next).font(KXFont.headline).foregroundStyle(KXColor.ink).lineLimit(2)
                    Text("in \(format.shortDistance(distance))").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                } else {
                    Text("Follow the route").font(KXFont.headline).foregroundStyle(KXColor.ink)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(format.distance(status.remainingMeters)).font(KXFont.bodyEmphasis.monospacedDigit()).foregroundStyle(KXColor.ink)
                Text("to go").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
        }
        .kxCard(status.isOffRoute ? .accent : .tinted)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("run.routeCard")
    }

    static func directionSymbol(_ text: String?) -> String {
        let lower = text?.lowercased() ?? ""
        if lower.contains("around") || lower.contains("u-turn") { return "arrow.uturn.down" }
        if lower.contains("slight left") || lower.contains("bear left") || lower.contains("keep left") { return "arrow.up.left" }
        if lower.contains("slight right") || lower.contains("bear right") || lower.contains("keep right") { return "arrow.up.right" }
        if lower.contains("left") { return "arrow.turn.up.left" }
        if lower.contains("right") { return "arrow.turn.up.right" }
        return "arrow.up"
    }

    private func header(trailing: AnyView) -> some View {
        HStack(spacing: KXSpacing.md) {
            KXIconButton(systemImage: "xmark", accessibilityLabel: model.phase == .ready ? "Close" : "Leave run", size: 36) {
                if model.phase == .ready {
                    model.cancelGettingReady()
                    onClose()
                } else { showLeave = true }
            }
            VStack(alignment: .leading, spacing: 0) {
                KXOverline(model.phase == .ready ? "Run" : "Run · live", color: KXColor.run)
                Text(model.title).font(KXFont.headline).textCase(.uppercase).foregroundStyle(KXColor.ink).lineLimit(1)
            }
            Spacer()
            trailing
            if model.phase == .running, let onMinimise {
                KXIconButton(systemImage: "chevron.down", accessibilityLabel: "Minimise", size: 36, action: onMinimise)
                    .accessibilityIdentifier("run.minimise")
            }
        }
        .padding(.horizontal, KXSpacing.screenMargin)
        .padding(.vertical, KXSpacing.sm)
    }

    /// Track mode: offered when the GPS looks like a track; then lane, laps and a lane change.
    @ViewBuilder
    private var trackCard: some View {
        let snapshot = model.snapshot
        if model.trackSuggested && !model.isTrackModeOn {
            VStack(alignment: .leading, spacing: KXSpacing.sm) {
                Label("Running on a track?", systemImage: "circle.dashed").font(KXFont.headline).foregroundStyle(KXColor.ink)
                Text("Track mode measures along your lane instead of GPS, so reps and laps are accurate. Which lane?")
                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                lanePicker
                HStack {
                    Button("Use track mode") { model.useTrack(lane: model.trackLane) }
                        .buttonStyle(.kx(.primary))
                        .accessibilityIdentifier("run.useTrack")
                    Button("No thanks") { model.dismissTrackSuggestion() }
                        .buttonStyle(.kx(.outlined))
                }
            }
            .kxCard(.accent)
        } else if let lane = snapshot.trackLane {
            HStack(spacing: KXSpacing.sm) {
                Image(systemName: "circle.dashed").foregroundStyle(KXColor.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Track mode · lane \(lane)").font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                    Text(String(format: "%.1f laps", snapshot.trackLaps ?? 0)).font(KXFont.caption.monospacedDigit())
                        .foregroundStyle(KXColor.inkSecondary)
                }
                Spacer()
                Menu {
                    Picker("Lane", selection: Binding(get: { lane }, set: { model.changeTrackLane($0) })) {
                        ForEach(1...8, id: \.self) { Text("Lane \($0)").tag($0) }
                    }
                    Button("Turn off track mode", role: .destructive) { model.stopTrack() }
                } label: {
                    Text("Lane").font(KXFont.captionEmphasis)
                }
                .buttonStyle(.kx(.outlined))
            }
            .kxCard(.tinted)
            .accessibilityElement(children: .contain)
        } else if snapshot.isFindingTrack == true {
            Label("Track mode: finding the track. Keep running; it locks on after about a lap.", systemImage: "circle.dashed")
                .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kxCard(.tinted)
        } else {
            // On a track but not suggested yet (or said no): turn it on by hand.
            Menu {
                ForEach(1...8, id: \.self) { lane in
                    Button("Lane \(lane)") { model.useTrack(lane: lane) }
                }
            } label: {
                Label("Track mode", systemImage: "circle.dashed").font(KXFont.captionEmphasis)
            }
            .buttonStyle(.kx(.outlined))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("run.trackMode")
        }
    }

    private var lanePicker: some View {
        HStack(spacing: 4) {
            ForEach(1...8, id: \.self) { lane in
                Button {
                    model.trackLane = lane
                } label: {
                    Text("\(lane)")
                        .font(KXFont.bodyEmphasis)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(model.trackLane == lane ? KXColor.onAccent : KXColor.ink)
                        .background(model.trackLane == lane ? KXColor.accent : KXColor.surface,
                                    in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lane \(lane)")
                .accessibilityAddTraits(model.trackLane == lane ? .isSelected : [])
            }
        }
    }

    private var segmentCard: some View {
        let snapshot = model.snapshot
        let tint = snapshot.segment.map { $0.kind == .work ? KXColor.warning : $0.kind == .recovery ? KXColor.other : KXColor.run } ?? KXColor.success
        return VStack(alignment: .leading, spacing: KXSpacing.sm) {
            if let segment = snapshot.segment {
                HStack(alignment: .firstTextBaseline) {
                    KXOverline(segment.label ?? segment.kind.displayName, color: tint)
                    Spacer()
                    if let next = snapshot.nextSegment {
                        Text("Next: \(next.label ?? next.kind.displayName) · \(format.segmentLength(next.length))")
                            .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    }
                }
                if let remaining = snapshot.segmentRemaining {
                    HStack(alignment: .firstTextBaseline, spacing: KXSpacing.xs) {
                        Text(format.segmentLength(remaining))
                            .font(KXFont.number(40, relativeTo: .largeTitle))
                            .foregroundStyle(KXColor.ink)
                        Text("left").font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                    }
                }
                KXProgressBar(value: snapshot.segmentProgress, tint: tint)
                if let target = segment.targetPace {
                    Text("\(segment.paceIsGuide == true ? "By effort, about" : "Target") \(format.paceRange(target))")
                        .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                }
            } else {
                KXOverline("Session complete", color: KXColor.success)
                Text("Keep going to cool down, or finish your run.").font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
            }
        }
        .padding(KXSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.16), KXColor.surface], startPoint: .topLeading, endPoint: .center))
                .background(KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }

    private var bigNumber: BigNumber { BigNumber(rawValue: bigNumberRaw) ?? .pace }

    private func value(_ number: BigNumber) -> (value: String, unit: String) {
        let snapshot = model.snapshot
        switch number {
        case .pace: return (snapshot.currentPace.map { Units.formatPace($0, units: model.units) } ?? "--:--", Units.paceUnitLabel(model.units))
        case .distance: return (Units.formatDistance(meters: snapshot.distanceMeters, units: model.units), Units.distanceUnitLabel(model.units))
        case .time: return (Units.formatMinutesSeconds(snapshot.elapsedSeconds), "")
        case .heartRate: return (snapshot.heartRate.map { "\(Int($0))" } ?? "--", "bpm")
        }
    }

    /// One figure very large (tap to switch between pace, distance, time and heart rate), where
    /// the pace sits in the target, then the other figures small.
    private var telemetryCard: some View {
        let snapshot = model.snapshot
        let big = bigNumber
        let shown = value(big)
        return VStack(spacing: KXSpacing.md) {
            HStack {
                KXOverline(big.label)
                Spacer()
                if snapshot.isPaused { KXChip(text: "Paused", variant: .warning) }
                else if !snapshot.gpsAvailable { KXChip(text: "Weak GPS", systemImage: "location.slash", variant: .warning) }
                else if model.isMirroringToWatch && model.watchNeedsOpening {
                    KXChip(text: "Open Kinetix on your watch", systemImage: "applewatch", variant: .warning)
                } else if model.isMirroringToWatch { KXChip(text: "On Apple Watch", systemImage: "applewatch") }
            }
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { bigNumberRaw = big.next.rawValue }
            } label: {
                VStack(spacing: 2) {
                    Text(shown.value)
                        .font(KXFont.number(96, relativeTo: .largeTitle))
                        .foregroundStyle(big == .pace ? paceColor(snapshot.paceStatus) : KXColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text([shown.unit, big == .pace ? statusText(snapshot.paceStatus) : "tap to switch"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(KXFont.captionEmphasis)
                        .foregroundStyle(big == .pace ? paceColor(snapshot.paceStatus) : KXColor.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(big.label) \(shown.value) \(shown.unit)")
            .accessibilityHint("Shows \(big.next.label.lowercased()) instead")
            .accessibilityIdentifier("run.bigNumber")
            if let target = snapshot.segment?.targetPace, snapshot.segment?.paceIsGuide != true {
                TargetPaceBar(target: target, current: snapshot.currentPace, status: snapshot.paceStatus)
                    .frame(height: 40)
            }
            Divider().overlay(KXColor.border)
            HStack(alignment: .top) {
                ForEach(BigNumber.allCases.filter { $0 != big }, id: \.self) { number in
                    let small = value(number)
                    KXMetric(label: number == .pace ? "Pace" : number.label, value: small.value, unit: small.unit.isEmpty ? nil : small.unit, size: .small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                KXMetric(label: "On target", value: snapshot.targetedSeconds > 0 ? "\(Int(snapshot.timeInTargetSeconds / snapshot.targetedSeconds * 100))" : "--",
                         unit: "%", size: .small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .kxCard()
    }

    private var pacerCard: some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            Toggle(isOn: $model.paceCuesEnabled) {
                Label("Earphone audio pacer", systemImage: "headphones").font(KXFont.bodyEmphasis)
            }
            .tint(KXColor.accent)
            if let last = model.announcements.last {
                VStack(alignment: .leading, spacing: KXSpacing.xxs) {
                    KXOverline(last.isCue ? "Live pacing cue" : "Last announcement", color: last.isCue ? KXColor.accent : KXColor.inkSecondary)
                    Text("“\(last.text)”").font(KXFont.callout).foregroundStyle(KXColor.ink)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .kxCard(model.announcements.last?.isCue == true ? .accent : .tinted)
    }

    /// A click at a set step rate, to help with cadence. Mixed over music.
    private var metronomeCard: some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            Toggle(isOn: Binding(get: { model.metronomeOn }, set: { model.setMetronome($0) })) {
                Label("Metronome", systemImage: "metronome").font(KXFont.bodyEmphasis)
            }
            .tint(KXColor.accent)
            .accessibilityIdentifier("run.metronome")
            if model.metronomeOn {
                HStack {
                    KXIconButton(systemImage: "minus", accessibilityLabel: "Slower step rate", variant: .neutral, size: 44) {
                        model.changeMetronome(by: -2)
                    }
                    Spacer()
                    VStack(spacing: 0) {
                        Text("\(model.metronomeStepsPerMinute)").font(KXFont.number(32, relativeTo: .title2)).foregroundStyle(KXColor.ink)
                        Text("steps per minute").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    KXIconButton(systemImage: "plus", accessibilityLabel: "Faster step rate", variant: .neutral, size: 44) {
                        model.changeMetronome(by: 2)
                    }
                }
                Text("Your music keeps playing at full volume while the metronome is on; voice cues play over it.")
                    .font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .kxCard(.tinted)
    }

    private var controls: some View {
        HStack(spacing: KXSpacing.md) {
            Button {
                model.skipSegment()
            } label: {
                Label("Skip", systemImage: "forward.end.fill")
            }
            .buttonStyle(.kx(.outlined))
            .disabled(model.snapshot.segment == nil)
            .accessibilityLabel("Skip to next segment")

            Button {
                model.togglePause()
            } label: {
                Label(model.snapshot.isPaused ? "Resume" : "Pause", systemImage: model.snapshot.isPaused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.kx(.inverted, fullWidth: true))

            Button("Finish") { showFinishConfirm = true }
                .buttonStyle(.kx(.primary))
        }
        .padding(KXSpacing.screenMargin)
        .background(KXColor.background)
    }

    private func paceColor(_ status: PaceRange.Position?) -> Color {
        switch status {
        case .onTarget: return KXColor.success
        case .tooFast: return KXColor.accent
        case .tooSlow: return KXColor.slate
        case nil: return KXColor.ink
        }
    }

    private func statusText(_ status: PaceRange.Position?) -> String {
        switch status {
        case .onTarget: return "On target"
        case .tooFast: return "Too fast"
        case .tooSlow: return "Too slow"
        case nil:
            if model.snapshot.segment?.paceIsGuide == true { return "By effort" }
            return model.snapshot.segment?.targetPace == nil ? "No target" : "Measuring…"
        }
    }
}

/// Route on a map (MapKit).
struct RouteMap: View {
    let route: [RoutePoint]
    /// A planned route, drawn underneath what's been run.
    var planned: [RouteCoordinate] = []
    var followLatest = false

    private var coordinates: [CLLocationCoordinate2D] {
        route.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private var plannedCoordinates: [CLLocationCoordinate2D] { planned.map(\.clCoordinate) }

    var body: some View {
        Map(position: .constant(cameraPosition), interactionModes: followLatest ? [] : .all) {
            if plannedCoordinates.count > 1 {
                MapPolyline(coordinates: plannedCoordinates)
                    .stroke(KXColor.teal.opacity(0.75), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if route.isEmpty, let start = plannedCoordinates.first {
                Annotation("Start", coordinate: start) {
                    Circle().fill(KXColor.success).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if coordinates.count > 1 {
                MapPolyline(coordinates: coordinates)
                    .stroke(KXColor.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let last = coordinates.last {
                Annotation("", coordinate: last) {
                    Circle().fill(KXColor.accent).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                }
            }
            if !followLatest, let first = coordinates.first {
                Annotation("Start", coordinate: first) {
                    Circle().fill(KXColor.success).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .accessibilityLabel(coordinates.isEmpty ? "Map: waiting for GPS" : "Map of your route")
    }

    private var cameraPosition: MapCameraPosition {
        if followLatest, let last = coordinates.last {
            return .camera(MapCamera(centerCoordinate: last, distance: 1200))
        }
        let all = coordinates.isEmpty ? plannedCoordinates : coordinates + plannedCoordinates
        guard !all.isEmpty else { return .automatic }
        let lats = all.map(\.latitude), lons = all.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.005, (lats.max()! - lats.min()!) * 1.4),
                                    longitudeDelta: max(0.005, (lons.max()! - lons.min()!) * 1.4))
        return .region(MKCoordinateRegion(center: center, span: span))
    }
}

/// After a treadmill run: the distance the treadmill showed (it's usually right; the phone
/// estimates). The run is corrected to it.
struct TreadmillDistanceSheet: View {
    let measured: Double
    let units: UnitSystem
    let onDone: (Double?) -> Void
    @State private var meters: Double

    init(measured: Double, units: UnitSystem, onDone: @escaping (Double?) -> Void) {
        self.measured = measured
        self.units = units
        self.onDone = onDone
        _meters = State(initialValue: max(measured, 100))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.lg) {
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                Text("What did the treadmill say?").font(KXFont.title).foregroundStyle(KXColor.ink)
                Text("Kinetix measured \(DisplayFormat(units: units).distance(measured, decimals: 2)). Type in the treadmill's distance and the run (pace and splits too) is corrected to it.")
                    .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DistanceField(meters: $meters, units: units)
                .padding(KXSpacing.md)
                .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
                .accessibilityIdentifier("run.treadmillDistance")
            Button("Use this distance") { onDone(meters) }
                .buttonStyle(.kx(.primary, fullWidth: true))
            Button("Keep Kinetix's distance") { onDone(nil) }
                .buttonStyle(.kx(.outlined, fullWidth: true))
        }
        .padding(KXSpacing.xl)
    }
}

/// After a structured treadmill run: each part with the speed Kinetix thinks it was run at,
/// ready to change (a warm-up done slower than planned, say). Distance and pace follow. Or type
/// the treadmill's total instead.
struct TreadmillPartsSheet: View {
    let summary: RunSummary
    let units: UnitSystem
    /// Speeds per part (km/h, nil = unchanged), or a total distance typed in instead.
    let onDone: ([Double?]?, Double?) -> Void
    @State private var speeds: [Double]
    @State private var typingTotal = false
    @State private var meters: Double

    init(summary: RunSummary, units: UnitSystem, onDone: @escaping ([Double?]?, Double?) -> Void) {
        self.summary = summary
        self.units = units
        self.onDone = onDone
        _speeds = State(initialValue: summary.segments.map { Self.measuredKmh($0) })
        _meters = State(initialValue: max(summary.distanceMeters, 100))
    }

    private static func measuredKmh(_ result: SegmentResult) -> Double {
        guard result.durationSeconds > 0, result.distanceMeters > 0 else { return 10 }
        return min(max((result.distanceMeters / result.durationSeconds * 3.6 * 10).rounded() / 10, 3), 25)
    }

    private var format: DisplayFormat { DisplayFormat(units: units) }
    private var step: Double { units == .metric ? 0.1 : 0.1609344 }

    /// The run's distance with these speeds.
    private var total: Double {
        summary.correctedSpeeds(changedSpeeds, units: units).distanceMeters
    }

    private var changedSpeeds: [Double?] {
        summary.segments.enumerated().map { index, result in
            abs(speeds[index] - Self.measuredKmh(result)) < 0.05 ? nil : speeds[index]
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KXSpacing.lg) {
                    Text("Check the speed you ran each part at. Did the warm-up end up slower than planned? Change it here and the distance and pace follow.")
                        .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if typingTotal {
                        DistanceField(meters: $meters, units: units)
                            .padding(KXSpacing.md)
                            .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
                            .accessibilityIdentifier("run.treadmillDistance")
                    } else {
                        ForEach(Array(summary.segments.enumerated()), id: \.offset) { index, result in
                            if result.durationSeconds >= 20 { partRow(index, result) }
                        }
                        HStack {
                            Text("Distance").font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                            Spacer()
                            Text(format.distance(total, decimals: 2)).font(KXFont.bodyEmphasis.monospacedDigit()).foregroundStyle(KXColor.ink)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Button(typingTotal ? "Save this distance" : "Save") {
                        if typingTotal { onDone(nil, meters) } else { onDone(changedSpeeds.contains { $0 != nil } ? changedSpeeds : nil, nil) }
                    }
                    .buttonStyle(.kx(.primary, fullWidth: true))
                    .accessibilityIdentifier("run.treadmillSave")
                    Button(typingTotal ? "Set the speed for each part instead" : "Type the treadmill's total distance instead") {
                        withAnimation { typingTotal.toggle() }
                    }
                    .buttonStyle(.kx(.outlined, fullWidth: true))
                    Button("Keep Kinetix's distance") { onDone(nil, nil) }
                        .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(KXSpacing.screenMargin)
            }
            .background(KXColor.background.ignoresSafeArea())
            .navigationTitle("Treadmill check")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func partRow(_ index: Int, _ result: SegmentResult) -> some View {
        let planned = result.segment.targetPace?.treadmillKilometresPerHour
        return HStack(spacing: KXSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(result.segment.label ?? Self.name(result.segment.kind)).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                Text(Duration.seconds(result.durationSeconds.rounded()).formatted(.time(pattern: .minuteSecond)) + (planned.map { " · planned \(TreadmillSpeed.text(kilometresPerHour: $0, units: units))" } ?? ""))
                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
            Spacer(minLength: KXSpacing.xs)
            CompactStepper(
                value: units == .metric ? String(format: "%.1f", speeds[index]) : String(format: "%.1f", speeds[index] / 1.609344),
                unit: units == .metric ? "km/h" : "mph",
                label: "\(result.segment.label ?? Self.name(result.segment.kind)) speed",
                allowsDecimal: true,
                onMinus: { speeds[index] = max(3, speeds[index] - step) },
                onPlus: { speeds[index] = min(25, speeds[index] + step) },
                onType: { typed in speeds[index] = min(max(units == .metric ? typed : typed * 1.609344, 3), 25) }
            )
            .frame(maxWidth: 170)
        }
        .padding(KXSpacing.sm)
        .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
    }

    static func name(_ kind: SegmentKind) -> String {
        switch kind {
        case .warmUp: return "Warm-up"
        case .work: return "Effort"
        case .recovery: return "Recovery"
        case .coolDown: return "Cool-down"
        case .steady: return "Steady"
        }
    }
}

/// Session effort (sRPE) after a run or workout.
struct EffortSheet: View {
    let title: String
    @State private var effort: Double
    let onSave: (Double) -> Void

    init(title: String, defaultEffort: Double, onSave: @escaping (Double) -> Void) {
        self.title = title
        _effort = State(initialValue: min(max(defaultEffort.rounded(), 1), 10))
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.xl) {
            VStack(alignment: .leading, spacing: KXSpacing.xs) {
                Text(title).font(KXFont.title).foregroundStyle(KXColor.ink)
                Text("Your effort rating feeds your training load, which balances running and lifting.")
                    .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
            }
            VStack(spacing: KXSpacing.sm) {
                HStack {
                    Text("\(Int(effort))").font(KXFont.metric).foregroundStyle(KXColor.accent)
                    Text("/ 10 · \(EffortSheet.label(for: effort))").font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                    Spacer()
                }
                Slider(value: $effort, in: 1...10, step: 1)
                    .tint(KXColor.accent)
                    .accessibilityLabel("Session effort")
                    .accessibilityValue("\(Int(effort)) out of 10, \(EffortSheet.label(for: effort))")
            }
            Button("Save") { onSave(effort) }
                .buttonStyle(.kx(.primary, fullWidth: true))
        }
        .padding(KXSpacing.xl)
    }

    static func label(for effort: Double) -> String {
        switch Int(effort) {
        case ...2: return "Very easy"
        case 3...4: return "Easy"
        case 5...6: return "Moderate"
        case 7...8: return "Hard"
        case 9: return "Very hard"
        default: return "Maximal"
        }
    }
}

/// Where the current pace sits against the target: the target as a green band in the middle,
/// slower to the left, faster to the right, and a dot for now.
struct TargetPaceBar: View {
    let target: PaceRange
    let current: Pace?
    let status: PaceRange.Position?

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = geo.size.width
                // The band takes the middle third; a band's width either side covers slower/faster.
                let low = target.fastest.secondsPerKm, high = target.slowest.secondsPerKm
                let bandSpan = max(high - low, 1)
                let x: CGFloat = {
                    guard let current else { return width / 2 }
                    let position = (high + bandSpan - current.secondsPerKm) / (bandSpan * 3)
                    return width * min(max(position, 0.02), 0.98)
                }()
                ZStack(alignment: .leading) {
                    Capsule().fill(KXColor.surfaceTint).frame(height: 8)
                    Capsule()
                        .fill(KXColor.success.opacity(0.22))
                        .overlay(Capsule().strokeBorder(KXColor.success, lineWidth: 1.5))
                        .frame(width: width / 3, height: 16)
                        .offset(x: width / 3)
                    if current != nil {
                        Circle()
                            .fill(status == .onTarget ? KXColor.success : status == .tooFast ? KXColor.accent : KXColor.slate)
                            .overlay(Circle().stroke(KXColor.surface, lineWidth: 4))
                            .frame(width: 24, height: 24)
                            .offset(x: x - 12)
                    }
                }
                .frame(height: 24)
            }
            .frame(height: 24)
            HStack {
                Text("slower")
                Spacer()
                Text(status == .onTarget ? "on target" : "target").foregroundStyle(status == .onTarget ? KXColor.success : KXColor.inkTertiary)
                Spacer()
                Text("faster")
            }
            .font(KXFont.caption)
            .foregroundStyle(KXColor.inkTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status == .onTarget ? "On target" : status == .tooFast ? "Faster than target" : status == .tooSlow ? "Slower than target" : "Target pace")
    }
}
