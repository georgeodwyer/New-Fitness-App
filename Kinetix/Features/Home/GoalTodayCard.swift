import SwiftUI
import TrainingEngine

/// The goal on Today: "HALF MARATHON · 112 DAYS", your predicted time now against your goal time,
/// and how the prediction has moved in the last four weeks (or where you are in the block until
/// there's four weeks of history). Tap for the plan's phases, or "How this is worked out" for
/// the runs behind the prediction.
struct GoalTodayCard: View {
    let outline: PlanOutline
    let profile: AthleteProfile?

    @State private var showPhases = false
    @State private var showBasis = false
    private var calendar: Calendar { .kinetix }

    private var currentIndex: Int? { outline.weekIndex(containing: .now, calendar: calendar) }

    private var daysToRace: Int? {
        guard let event = outline.eventDate else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: event)).day
    }

    private var predicted: Double? {
        guard let profile, let meters = profile.goal.raceDistanceMeters else { return nil }
        return PaceZones(vdot: FormService.predictionVDOT(for: profile)).predictedTime(distanceMeters: meters)
    }

    private var heading: String {
        var parts = [profile?.goal.displayName.uppercased() ?? "YOUR PLAN"]
        if let days = daysToRace {
            parts.append(days > 0 ? "\(days) DAY\(days == 1 ? "" : "S")" : "RACE DAY")
        } else if let index = currentIndex {
            parts.append("WEEK \(index + 1) OF \(outline.weeks.count)")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let prediction = predicted
        let change = prediction.flatMap { PredictionHistory.change(now: $0, goal: profile?.goal) }
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            KXOverline(heading)
            if let prediction {
                HStack(alignment: .top) {
                    column("Predicted now", Units.formatMinutesSeconds(prediction), primary: true)
                    if let goal = profile?.goalTimeSeconds {
                        column("Your goal", Units.formatMinutesSeconds(goal), primary: false)
                    } else if let index = currentIndex {
                        column("Your block", "Week \(index + 1) of \(outline.weeks.count)", primary: false)
                    }
                }
            } else if let index = currentIndex {
                column("Your block", "Week \(index + 1) of \(outline.weeks.count)", primary: true)
            }
            strip(change: change, prediction: prediction)
            if prediction != nil {
                Button { showBasis = true } label: {
                    HStack(spacing: KXSpacing.xxs) {
                        Image(systemName: "info.circle")
                        Text("How this is worked out")
                    }
                    .font(KXFont.captionEmphasis)
                    .foregroundStyle(KXColor.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.goal.basis")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kxCard()
        .contentShape(Rectangle())
        .onTapGesture { showPhases = true }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show the plan's phases") { showPhases = true }
        .accessibilityIdentifier("today.goal")
        .sheet(isPresented: $showPhases) { PlanPhasesView(outline: outline) }
        .sheet(isPresented: $showBasis) {
            if let profile, let prediction { PredictionBasisView(profile: profile, prediction: prediction) }
        }
        .onAppear { if let prediction { PredictionHistory.record(prediction, goal: profile?.goal) } }
    }

    private func column(_ label: String, _ value: String, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            Text(value)
                .font(KXFont.number(30, relativeTo: .title))
                .foregroundStyle(primary ? KXColor.ink : KXColor.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "↓ 1:40 faster than 4 weeks ago · 2:11 to go", else this week's phase.
    @ViewBuilder
    private func strip(change: Double?, prediction: Double?) -> some View {
        if let change, abs(change) >= 1 {
            let faster = change < 0
            let toGo = profile?.goalTimeSeconds.flatMap { goal in prediction.map { $0 - goal } }
            HStack(spacing: KXSpacing.sm) {
                Text("\(faster ? "↓" : "↑") \(Units.formatMinutesSeconds(abs(change)))")
                    .font(KXFont.bodyEmphasis)
                    .foregroundStyle(faster ? KXColor.success : KXColor.warning)
                Text((faster ? "faster" : "slower") + " than 4 weeks ago"
                     + (toGo.map { $0 > 0 ? " · \(Units.formatMinutesSeconds($0)) to go" : " · on goal pace" } ?? ""))
                    .font(KXFont.caption)
                    .foregroundStyle(KXColor.ink)
                Spacer(minLength: 0)
            }
            .padding(KXSpacing.sm)
            .background((faster ? KXColor.success : KXColor.warning).opacity(0.14), in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
        } else if let index = currentIndex {
            let week = outline.weeks[index]
            Text("Week \(index + 1) of \(outline.weeks.count) · \(week.phase.displayName)\(week.isRecoveryWeek ? " · easier week" : "")")
                .font(KXFont.caption)
                .foregroundStyle(KXColor.inkSecondary)
        }
    }
}

/// The predicted race time, kept once a day, so Today can say how it's moved over four weeks.
enum PredictionHistory {
    static let key = "goal.predictionHistory"

    private static func load(_ defaults: UserDefaults) -> [String: Double] {
        (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:]
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.kinetix.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Saves today's prediction (one per day, a year kept). A new goal starts a new history.
    static func record(_ seconds: Double, goal: TrainingGoal?, now: Date = .now, defaults: UserDefaults = .standard) {
        let goalKey = "goal.predictionHistory.goal"
        let goalName = goal.map { String(describing: $0) } ?? ""
        var history = load(defaults)
        if defaults.string(forKey: goalKey) != goalName {
            history = [:]
            defaults.set(goalName, forKey: goalKey)
        }
        history[day(now)] = seconds
        let cutoff = day(now.addingTimeInterval(-366 * 86_400))
        history = history.filter { $0.key >= cutoff }
        defaults.set(history, forKey: key)
    }

    /// Seconds faster (negative) or slower than the prediction about four weeks ago (nil when
    /// there isn't one from 4 to 6 weeks back).
    static func change(now seconds: Double, goal: TrainingGoal?, now date: Date = .now, defaults: UserDefaults = .standard) -> Double? {
        let goalName = goal.map { String(describing: $0) } ?? ""
        guard defaults.string(forKey: "goal.predictionHistory.goal") == goalName else { return nil }
        let history = load(defaults)
        let newest = day(date.addingTimeInterval(-28 * 86_400))
        let oldest = day(date.addingTimeInterval(-42 * 86_400))
        guard let then = history.filter({ $0.key <= newest && $0.key >= oldest }).max(by: { $0.key < $1.key })?.value else { return nil }
        return seconds - then
    }
}

/// "How this is worked out": the runs behind the predicted time, how recent running affects it,
/// and the method in plain English.
struct PredictionBasisView: View {
    let profile: AthleteProfile
    let prediction: Double
    @Environment(\.dismiss) private var dismiss

    private var basis: FormService.Basis? { FormService.formVDOT == nil ? nil : FormService.basis }
    private var distance: String { FormService.distanceName(FormService.goalMeters(profile.goal)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KXSpacing.lg) {
                    VStack(alignment: .leading, spacing: KXSpacing.xxs) {
                        KXOverline("Predicted \(distance)")
                        Text(Units.formatMinutesSeconds(prediction)).font(KXFont.number(40, relativeTo: .largeTitle))
                    }
                    if let basis, !basis.signals.isEmpty {
                        section("Based on") {
                            ForEach(Array(basis.signals.enumerated()), id: \.offset) { _, signal in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(describe(signal)).font(KXFont.body).foregroundStyle(KXColor.ink)
                                    Spacer(minLength: KXSpacing.sm)
                                    Text(signal.date.formatted(.dateTime.day().month(.abbreviated)))
                                        .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                                }
                            }
                        }
                        section("Recent running") {
                            Text(consistencyText(basis)).font(KXFont.callout).foregroundStyle(KXColor.ink)
                        }
                    } else {
                        section("Based on") {
                            Text("Your training paces, from the race time or fitness you gave. Once you've had a couple of quicker runs or interval sessions in the last six weeks, your recent runs take over.")
                                .font(KXFont.callout).foregroundStyle(KXColor.ink)
                        }
                    }
                    section("How it works") {
                        Text("""
                        Kinetix looks at your runs from the last six weeks and finds your fastest efforts (your quickest 5 km within a run, for example) and how your interval reps compared with their targets. Easy runs don't count against you: they're meant to be slower.

                        The best few are averaged, with older ones counting a little less. If you've run a lot less than usual over the last two weeks, it eases back by up to 2%. It never moves more than 5% from your training paces in one go.

                        That fitness is turned into a race time using the Daniels running formula.
                        """)
                        .font(KXFont.callout)
                        .foregroundStyle(KXColor.inkSecondary)
                    }
                }
                .padding(KXSpacing.screenMargin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(KXColor.background)
            .navigationTitle("Your prediction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            KXOverline(title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kxCard()
    }

    /// "Best 5 km in a run: 21:30", "6 reps, 3% quicker than set", "Interval session, 8 reps".
    private func describe(_ signal: FormEstimate.Signal) -> String {
        switch signal.kind {
        case .bestEffort(let meters, let seconds):
            let name = BestEffortDistance(rawValue: meters)?.displayName ?? "\(Int(meters)) m"
            return "Best \(name) in a run: \(Units.formatMinutesSeconds(seconds))"
        case .reps(let count, let percent):
            let rounded = Int(percent.rounded())
            let pace = rounded == 0 ? "right on target" : rounded > 0 ? "\(rounded)% quicker than set" : "\(-rounded)% slower than set"
            return "\(count) reps, \(pace)"
        case .intervals(let count):
            return "Interval session, \(count) reps"
        }
    }

    private func consistencyText(_ basis: FormService.Basis) -> String {
        guard let volume = basis.volume else { return "Not enough running history yet to compare with your usual." }
        let recent = Int(volume.recentKmPerWeek.rounded()), usual = Int(volume.usualKmPerWeek.rounded())
        let line = "About \(recent) km a week over the last two weeks, against your usual \(usual) km."
        if basis.consistencyEase > 0.0005 {
            let percent = String(format: "%.1f", basis.consistencyEase * 100)
            return line + " That's well below usual, so the prediction is eased by \(percent)%. A couple of normal weeks puts it back."
        }
        return line + " That's close enough to usual that it doesn't change the prediction."
    }
}
