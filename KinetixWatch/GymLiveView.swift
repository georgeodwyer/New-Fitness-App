import SwiftUI
import TrainingEngine

/// A gym session from the iPhone: what's next, heart rate coloured by zone, the set or rest
/// timer, and Start set / Finish set (also on double tap and the crown). Swipe right for End.
struct GymLiveView: View {
    @State private var workout = RunWorkoutManager.shared
    @State private var page = 1
    @State private var confirmEnd = false
    /// When the current rest first showed, for the ring's full length.
    @State private var restSeenAt: Date?

    var body: some View {
        TabView(selection: $page) {
            controls.tag(0)
            main.tag(1)
        }
        .tabViewStyle(.page)
        // Crown forward starts or finishes a set (same firm turn as on runs); back does nothing.
        .modifier(CrownGesture(settings: workout.controls,
                               isEnabled: frame.map { !$0.isComplete } ?? false,
                               symbol: { direction in
                                   guard direction == .forward else { return nil }
                                   return frame?.setStartedAt == nil ? "play.fill" : "checkmark"
                               },
                               tint: { _ in frame?.setStartedAt == nil ? WatchColor.lift : WatchColor.good },
                               action: { _ in workout.gymPrimary() }))
        .onAppear {
            if frame?.restEndsAt != nil { restSeenAt = Date() }
        }
        .onChange(of: frame?.restEndsAt) { _, _ in restSeenAt = Date() }
        .confirmationDialog("Stop showing this session?", isPresented: $confirmEnd) {
            Button("Stop showing") { Task { await workout.end() } }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("Your iPhone keeps recording it.")
        }
    }

    private var frame: GymMirrorFrame? { workout.gymFrame }

    private var main: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 3) {
                WatchOverline(frame?.title ?? "Gym", color: WatchColor.lift)
                Text((frame?.isComplete == true ? "All sets done" : (frame?.exercise ?? "Waiting for iPhone…")).uppercased())
                    .font(WatchFont.title(19))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let setText = frame?.setText, frame?.isComplete != true {
                    // What to lift: the most important line, so it's big and white.
                    Text(setText).font(WatchFont.title(22)).lineLimit(1).minimumScaleFactor(0.6)
                }
                if let frame, frame.setsTotal > 0 {
                    setDots(frame)
                }
                if let rest = frame?.restEndsAt, rest > context.date, frame?.setStartedAt == nil {
                    HStack(alignment: .center, spacing: 6) {
                        restRing(until: rest, now: context.date)
                        Spacer(minLength: 4)
                        heartRateCompact
                    }
                } else {
                    heartRate
                    timer(at: context.date)
                }
                Spacer(minLength: 0)
                if let frame, !frame.isComplete {
                    let starting = frame.setStartedAt == nil
                    Button {
                        workout.gymPrimary()
                    } label: {
                        Text(starting ? "Start set" : "Finish set")
                    }
                    .buttonStyle(WatchFilledButtonStyle(color: starting ? WatchColor.lift : WatchColor.good))
                    .modifier(PrimaryDoubleTap())
                }
                if workout.isPhoneLinkStale {
                    Label("Waiting for iPhone…", systemImage: "iphone.slash").font(.caption2).foregroundStyle(WatchColor.warning)
                }
            }
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// One bar per set: done, in progress, to do.
    private func setDots(_ frame: GymMirrorFrame) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<min(frame.setsTotal, 12), id: \.self) { index in
                Capsule()
                    .fill(index < frame.setsDone ? WatchColor.lift
                          : index == frame.setsDone ? WatchColor.lift.opacity(0.4) : WatchColor.surface2)
                    .frame(height: 9)
            }
        }
        .accessibilityLabel("\(frame.setsDone) of \(frame.setsTotal) sets done")
    }

    /// The rest countdown as a ring.
    private func restRing(until end: Date, now: Date) -> some View {
        let left = end.timeIntervalSince(now)
        let total = max(end.timeIntervalSince(restSeenAt ?? now), left, 1)
        return ZStack {
            Circle().stroke(WatchColor.surface2, lineWidth: 5)
            Circle().trim(from: 0, to: left / total)
                .stroke(WatchColor.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(Units.formatMinutesSeconds(left)).font(WatchFont.number(24)).minimumScaleFactor(0.7).lineLimit(1)
                Text("REST").font(WatchFont.unit).tracking(0.8).foregroundStyle(WatchColor.inkSecondary)
            }
            .padding(.horizontal, 6)
        }
        .frame(width: 72 * WatchSize.scale, height: 72 * WatchSize.scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rest, \(Int(left)) seconds left")
    }

    /// Heart rate beside the rest timer.
    private var heartRateCompact: some View {
        let bpm = workout.liveHeartRate
        let zone = bpm.flatMap { value in frame.map { $0.zone(for: value) } } ?? 0
        return VStack(alignment: .trailing, spacing: 0) {
            Text(bpm.map { "\(Int($0.rounded()))" } ?? "--")
                .font(WatchFont.number(26))
                .foregroundStyle(zone > 0 ? WatchColor.zone(zone) : WatchColor.bad)
            Text(zone > 0 ? "BPM · Z\(zone)" : "BPM").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var heartRate: some View {
        let bpm = workout.liveHeartRate
        let zone = bpm.flatMap { value in frame.map { $0.zone(for: value) } } ?? 0
        let color = zone > 0 ? WatchColor.zone(zone) : WatchColor.bad
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(bpm.map { "\(Int($0.rounded()))" } ?? "--").font(WatchFont.number(40)).foregroundStyle(color)
                Text(zone > 0 ? "BPM · Z\(zone)" : "BPM").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
            }
            if zone > 0 { WatchZoneBar(zone: zone) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func timer(at now: Date) -> some View {
        if let started = frame?.setStartedAt {
            Text("SET \(Units.formatMinutesSeconds(now.timeIntervalSince(started)))")
                .font(WatchFont.title(15)).foregroundStyle(WatchColor.good)
        } else if let frame, !frame.isComplete {
            Text("\(frame.setsDone) OF \(frame.setsTotal) SETS").font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            LockButton()
            Button {
                confirmEnd = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 32, height: 32)
                        .background(WatchColor.bad, in: Circle())
                    Text("END").font(WatchFont.title(13)).tracking(0.8).foregroundStyle(WatchColor.bad)
                }
                .frame(maxWidth: .infinity, minHeight: 70)
                .background(WatchColor.bad.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            Text("Finish the session on your iPhone.").font(.caption2).foregroundStyle(WatchColor.inkSecondary)
        }
    }
}

/// Double tap (finger and thumb) presses Start set / Finish set, on watchOS 11+.
private struct PrimaryDoubleTap: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}
