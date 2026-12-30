import SwiftUI
import SwiftData
import TrainingEngine

/// On Profile: the latest medals and a way into the cabinet.
struct TrophyCabinetCard: View {
    let units: UnitSystem
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<RunLogModel> { $0.isFinished && $0.deletedAt == nil }) private var runs: [RunLogModel]
    @Query(filter: #Predicate<StrengthLogModel> { $0.isFinished && $0.deletedAt == nil }) private var lifts: [StrengthLogModel]
    @State private var cabinet: MilestoneService.Cabinet?

    var body: some View {
        NavigationLink { TrophyCabinetView(units: units) } label: {
            VStack(alignment: .leading, spacing: KXSpacing.md) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        KXOverline("Trophy cabinet")
                        Text(summary).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                }
                HStack(spacing: KXSpacing.md) {
                    ForEach(latest) { earned in
                        MedalView(milestone: earned.milestone, size: 64)
                    }
                    if latest.isEmpty, let next = cabinet?.next.first {
                        MedalView(milestone: next.milestone, size: 64, earned: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Next: \(next.milestone.title)").font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                            Text(next.progress).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .kxCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.trophies")
        .task(id: runs.count + lifts.count * 10_000) {
            cabinet = MilestoneService.cabinet(in: context, units: units)
        }
    }

    private var latest: [Milestones.Earned] { Array((cabinet?.earned ?? []).suffix(4).reversed()) }

    private var summary: String {
        guard let cabinet else { return "Milestones and personal bests" }
        let total = Milestones.catalogue.count
        return "\(cabinet.earned.count) of \(total) milestones · \(cabinet.bests.count) personal bests"
    }
}

/// Every milestone earned (in colour), the next one in each group (greyed, with how close you
/// are), and your personal bests. Tap any to share it.
struct TrophyCabinetView: View {
    let units: UnitSystem
    @Environment(\.modelContext) private var context
    @State private var cabinet: MilestoneService.Cabinet?
    @State private var sharing: Trophy?
    @State private var lockedInfo: Milestones.Locked?

    private let columns = [GridItem(.flexible(), spacing: KXSpacing.md), GridItem(.flexible(), spacing: KXSpacing.md),
                           GridItem(.flexible(), spacing: KXSpacing.md)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KXSpacing.xl) {
                if let cabinet {
                    Text("\(cabinet.earned.count) of \(Milestones.catalogue.count) milestones · \(cabinet.bests.count) personal bests")
                        .font(KXFont.callout).foregroundStyle(KXColor.inkSecondary)
                    ForEach(Milestones.Family.allCases, id: \.self) { family in
                        familySection(family, cabinet: cabinet)
                    }
                    bestsSection(cabinet)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(KXSpacing.screenMargin)
        }
        .background(KXColor.background.ignoresSafeArea())
        .navigationTitle("Trophy cabinet")
        .task { cabinet = MilestoneService.cabinet(in: context, units: units) }
        .sheet(item: $sharing) { trophy in TrophyShareView(trophy: trophy, units: units) }
        .alert(lockedInfo?.milestone.title ?? "", isPresented: Binding(get: { lockedInfo != nil }, set: { if !$0 { lockedInfo = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Not earned yet. \(lockedInfo?.progress ?? "")")
        }
    }

    @ViewBuilder
    private func familySection(_ family: Milestones.Family, cabinet: MilestoneService.Cabinet) -> some View {
        let earned = cabinet.earned.filter { $0.milestone.family == family }
        let next = cabinet.next.filter { $0.milestone.family == family }
        if !earned.isEmpty || !next.isEmpty {
            VStack(alignment: .leading, spacing: KXSpacing.md) {
                KXOverline(family.title)
                LazyVGrid(columns: columns, spacing: KXSpacing.lg) {
                    ForEach(earned) { item in
                        Button { sharing = .milestone(item) } label: {
                            medalCell(item.milestone, earned: true, line: item.date.formatted(.dateTime.month(.abbreviated).year()))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shares it")
                    }
                    ForEach(next) { item in
                        Button { lockedInfo = item } label: {
                            medalCell(item.milestone, earned: false, line: item.progress)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func medalCell(_ milestone: Milestones.Milestone, earned: Bool, line: String) -> some View {
        VStack(spacing: 6) {
            MedalView(milestone: milestone, size: 84, earned: earned)
            Text(milestone.title).font(KXFont.captionEmphasis)
                .foregroundStyle(earned ? KXColor.ink : KXColor.inkSecondary)
                .multilineTextAlignment(.center).lineLimit(2)
            Text(line).font(KXFont.caption2).foregroundStyle(KXColor.inkSecondary).multilineTextAlignment(.center).lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func bestsSection(_ cabinet: MilestoneService.Cabinet) -> some View {
        if !cabinet.bests.isEmpty {
            VStack(alignment: .leading, spacing: KXSpacing.sm) {
                KXOverline("Personal bests")
                ForEach(ordered(cabinet.bests)) { best in
                    Button { sharing = .best(best) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(best.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                                Text(line(for: best)).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                            }
                            Spacer()
                            Text(best.valueText(units: units))
                                .font(KXFont.number(22, relativeTo: .title3))
                                .foregroundStyle(TrophyColor.accent(.best(best)))
                            Image(systemName: "square.and.arrow.up").font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                        }
                        .padding(KXSpacing.md)
                        .background(KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shares it")
                }
            }
        }
    }

    /// Race distances shortest first, then longest run, then lifts by name.
    private func ordered(_ bests: [PersonalBests.Best]) -> [PersonalBests.Best] {
        bests.sorted { a, b in
            func key(_ best: PersonalBests.Best) -> (Int, Double, String) {
                switch best.kind {
                case .distance(let distance): return (0, distance.meters, "")
                case .longestRun: return (1, 0, "")
                case .lift: return (2, 0, best.name)
                }
            }
            return key(a) < key(b)
        }
    }

    private func line(for best: PersonalBests.Best) -> String {
        let date = best.date.formatted(.dateTime.day().month(.abbreviated).year())
        return best.improvementText(units: units).map { "\(date) · \($0)" } ?? date
    }
}
