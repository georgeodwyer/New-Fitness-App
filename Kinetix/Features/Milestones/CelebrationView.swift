import SwiftUI
import UIKit
import TrainingEngine

/// The full-screen moment after a session: the medal drops in (with a thud and confetti), or a
/// new best counts down from the old one and its line draws in. Then Share or Done.
struct CelebrationView: View {
    let celebration: Celebration
    let units: UnitSystem
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false
    @State private var progress: Double = 0
    @State private var sharing: Trophy?
    @State private var bestLine: [Double] = []

    private var content: TrophyContent { TrophyContent(celebration.main, units: units) }

    var body: some View {
        ZStack {
            CardColor.ground.ignoresSafeArea()
            RadialGradient(colors: [content.accent.opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.28), startRadius: 10, endRadius: 380)
                .ignoresSafeArea()
                .opacity(landed ? 1 : 0)
            if landed && !reduceMotion { ConfettiView().ignoresSafeArea() }
            VStack(spacing: KXSpacing.lg) {
                Text(overline)
                    .font(CardFont.label(14)).tracking(3)
                    .foregroundStyle(content.accent)
                    .padding(.top, KXSpacing.xl)
                switch celebration.main {
                case .milestone(let earned): milestoneHero(earned)
                case .best(let best): bestHero(best)
                }
                if !celebration.others.isEmpty { others }
                Spacer(minLength: 0)
                VStack(spacing: KXSpacing.sm) {
                    Button { sharing = celebration.main } label: {
                        Text("Share it").font(CardFont.condensed(19)).tracking(1).textCase(.uppercase)
                            .foregroundStyle(CardColor.onVolt)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(content.accent, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .accessibilityIdentifier("celebration.share")
                    Button { dismiss() } label: {
                        Text(celebration.main.isMilestone ? "Add to my trophy cabinet" : "Done")
                            .font(KXFont.bodyEmphasis)
                            .foregroundStyle(CardColor.ink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(CardColor.surfaceTint, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .accessibilityIdentifier("celebration.done")
                }
            }
            .padding(.horizontal, KXSpacing.lg)
            .padding(.bottom, KXSpacing.lg)
        }
        .environment(\.colorScheme, .dark)
        .sheet(item: $sharing) { trophy in TrophyShareView(trophy: trophy, units: units) }
        .task { await play() }
    }

    private var overline: String {
        switch celebration.main {
        case .milestone: return "MILESTONE UNLOCKED"
        case .best: return "NEW PERSONAL BEST"
        }
    }

    // MARK: Milestone

    private func milestoneHero(_ earned: Milestones.Earned) -> some View {
        VStack(spacing: KXSpacing.md) {
            MedalView(milestone: earned.milestone, size: 190)
                .scaleEffect(landed ? 1 : 2.4)
                .rotationEffect(.degrees(landed ? 0 : -25))
                .opacity(landed ? 1 : 0)
                .padding(.vertical, KXSpacing.sm)
            Text(heroTitle(earned.milestone))
                .font(CardFont.condensed(46))
                .foregroundStyle(CardColor.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text("\(earned.detail) · \(earned.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
                .font(KXFont.body)
                .foregroundStyle(CardColor.inkSecondary)
                .multilineTextAlignment(.center)
        }
    }

    /// "Your first 10K", "Sub-25 5K", "100 kg squat".
    private func heroTitle(_ milestone: Milestones.Milestone) -> String {
        milestone.family == .distance ? "Your \(milestone.title.lowercased().replacingOccurrences(of: "k", with: "K"))" : milestone.title
    }

    // MARK: Best

    private func bestHero(_ best: PersonalBests.Best) -> some View {
        VStack(spacing: KXSpacing.sm) {
            Text(best.name.uppercased()).font(CardFont.condensed(26)).foregroundStyle(CardColor.inkSecondary)
            Text(countingValue(best))
                .font(CardFont.condensed(best.reps == nil ? 96 : 64))
                .monospacedDigit()
                .foregroundStyle(content.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            if let improvement = content.improvement {
                Text(improvement.uppercased())
                    .font(CardFont.condensed(18, .condensedSemiBold)).tracking(1)
                    .foregroundStyle(CardColor.good)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(CardColor.good.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                    .opacity(landed ? 1 : 0)
            }
            if bestLine.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("YOUR \(best.name.uppercased()) OVER TIME").font(CardFont.label(12)).tracking(2).foregroundStyle(CardColor.inkSecondary)
                    BestLine(values: bestLine, lowerIsBetter: best.lowerIsBetter, colour: content.accent)
                        .trim(from: 0, to: progress)
                        .stroke(content.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .frame(height: 90)
                }
                .padding(.top, KXSpacing.md)
                .accessibilityHidden(true)
            }
            Text(content.detail).font(KXFont.callout).foregroundStyle(CardColor.inkSecondary)
        }
    }

    /// The value counting from the old best to the new one.
    private func countingValue(_ best: PersonalBests.Best) -> String {
        guard let previous = best.previous else { return best.valueText(units: units) }
        let shown = previous + (best.value - previous) * progress
        var copy = best
        copy.value = progress >= 1 ? best.value : (best.lowerIsBetter ? shown.rounded() : (shown * 2).rounded() / 2)
        return copy.valueText(units: units)
    }

    // MARK: Others

    private var others: some View {
        VStack(alignment: .leading, spacing: KXSpacing.xs) {
            Text("ALSO TODAY").font(CardFont.label(12)).tracking(2).foregroundStyle(CardColor.inkSecondary)
            ForEach(celebration.others) { trophy in
                Button { sharing = trophy } label: {
                    HStack {
                        Circle().fill(TrophyColor.accent(trophy)).frame(width: 10, height: 10)
                        Text(trophy.title).font(KXFont.bodyEmphasis).foregroundStyle(CardColor.ink)
                        Spacer()
                        Text(TrophyContent(trophy, units: units).value).font(KXFont.bodyEmphasis.monospacedDigit())
                            .foregroundStyle(TrophyColor.accent(trophy))
                        Image(systemName: "square.and.arrow.up").font(KXFont.caption).foregroundStyle(CardColor.inkSecondary)
                    }
                    .padding(KXSpacing.sm)
                    .background(CardColor.surface, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .opacity(landed ? 1 : 0)
    }

    // MARK: Animation

    @MainActor private func play() async {
        if case .best(let best) = celebration.main {
            let all = MilestoneService.cabinet(in: context, units: units).bestHistory.filter { $0.kind == best.kind && $0.date <= best.date }
            bestLine = (all.first?.previous.map { [$0] } ?? []) + all.map(\.value)
        }
        if reduceMotion {
            landed = true
            progress = 1
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { landed = true }
        try? await Task.sleep(for: .milliseconds(330))
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeOut(duration: 1.3)) { progress = 1 }
    }
}

private extension Trophy {
    var isMilestone: Bool {
        if case .milestone = self { return true }
        return false
    }
}

/// A best over time, drawn so "better" always goes up.
private struct BestLine: Shape {
    let values: [Double]
    let lowerIsBetter: Bool
    let colour: Color

    func path(in rect: CGRect) -> Path {
        guard values.count > 1, let low = values.min(), let high = values.max() else { return Path() }
        let span = max(high - low, 0.0001)
        var path = Path()
        for (index, value) in values.enumerated() {
            let x = rect.minX + rect.width * CGFloat(index) / CGFloat(values.count - 1)
            let better = lowerIsBetter ? (high - value) / span : (value - low) / span
            let y = rect.maxY - rect.height * CGFloat(better)
            if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }
}

/// Checks for new milestones and bests when `trigger` changes (or the view appears) and shows
/// the celebration full screen. Off in UI tests, so it never covers what they're checking.
struct CelebrationPresenter: ViewModifier {
    let units: UnitSystem
    var trigger: Int = 0
    var isEnabled = true
    @Environment(\.modelContext) private var context
    @State private var celebration: Celebration?

    func body(content: Content) -> some View {
        content
            .task(id: "\(trigger)-\(isEnabled)") {
                guard isEnabled, !LaunchOptions().isUITesting else { return }
                // Let the screen settle (and the session save) first.
                try? await Task.sleep(for: .milliseconds(600))
                guard celebration == nil, let found = MilestoneService.check(in: context, units: units) else { return }
                celebration = found
            }
            .fullScreenCover(item: $celebration) { celebration in
                CelebrationView(celebration: celebration, units: units)
            }
    }
}

extension View {
    func celebrations(units: UnitSystem, trigger: Int = 0, isEnabled: Bool = true) -> some View {
        modifier(CelebrationPresenter(units: units, trigger: trigger, isEnabled: isEnabled))
    }
}
