import SwiftUI
import SwiftData
import TrainingEngine

extension StrengthPlanComparison {
    /// This workout against the planned session it counted as (nil when it wasn't a plan session).
    @MainActor
    static func forLog(_ log: StrengthLogModel, in context: ModelContext) -> StrengthPlanComparison? {
        guard !log.isFunctional, let id = log.plannedSessionId else { return nil }
        let descriptor = FetchDescriptor<PlannedSessionModel>(predicate: #Predicate { $0.id == id })
        guard let planned = (try? context.fetch(descriptor))?.first, let prescription = planned.strengthPrescription,
              !prescription.exercises.isEmpty else { return nil }
        let done = log.orderedSets.map {
            DoneSet(exerciseOrder: $0.exerciseOrder, name: $0.exerciseName, weightKg: $0.isBodyweight ? nil : $0.actualWeightKg,
                    reps: $0.actualReps, completed: $0.isCompleted)
        }
        return compare(planned: prescription.exercises, done: done)
    }
}

/// Planned vs done for a gym session, exercise by exercise (like a run's planned vs actual).
struct StrengthPlanCard: View {
    let comparison: StrengthPlanComparison
    let units: UnitSystem

    private var format: DisplayFormat { DisplayFormat(units: units) }

    var body: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            KXSectionHeader("Planned vs done", subtitle: "\(comparison.setsDone) of \(comparison.plannedSets) planned sets")
            ProgressView(value: min(comparison.share, 1))
                .tint(comparison.share >= 0.999 ? KXColor.success : KXColor.lift)
                .accessibilityLabel("\(Int((comparison.share * 100).rounded()))% of planned sets done")
            ForEach(comparison.rows) { row in
                HStack(alignment: .top, spacing: KXSpacing.sm) {
                    Image(systemName: symbol(row.status))
                        .foregroundStyle(color(row.status))
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(KXFont.bodyEmphasis).foregroundStyle(row.status == .skipped ? KXColor.inkTertiary : KXColor.ink)
                        if let plannedName = row.plannedName {
                            Text("Instead of \(plannedName)").font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                        }
                        if row.status != .added {
                            Text("Planned \(planned(row))").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                        }
                        Text(row.status == .skipped ? "Not done" : "Done \(done(row))")
                            .font(KXFont.caption).foregroundStyle(row.status == .skipped ? KXColor.inkTertiary : KXColor.ink)
                    }
                    Spacer(minLength: 0)
                    Text(label(row.status)).font(KXFont.captionEmphasis).foregroundStyle(color(row.status))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .kxCard()
        .accessibilityIdentifier("gym.planVsDone")
    }

    private func planned(_ row: StrengthPlanComparison.Row) -> String {
        let reps = row.plannedReps.map { $0.lower == $0.upper ? "\($0.lower)" : "\($0.lower)–\($0.upper)" } ?? "–"
        return "\(row.plannedSets) × \(reps)" + (row.plannedWeightKg.map { $0 > 0 ? " · \(format.weight($0))" : "" } ?? "")
    }

    private func done(_ row: StrengthPlanComparison.Row) -> String {
        let reps: String
        switch (row.doneReps, row.doneRepsMax) {
        case let (low?, high?) where low != high: reps = "\(low)–\(high)"
        case let (low?, _): reps = "\(low)"
        default: reps = "–"
        }
        return "\(row.doneSets) × \(reps)" + (row.doneWeightKg.map { " · \(format.weight($0))" } ?? "")
    }

    private func symbol(_ status: StrengthPlanComparison.Status) -> String {
        switch status {
        case .asPlanned: return "checkmark.circle.fill"
        case .beyond: return "arrow.up.circle.fill"
        case .short: return "arrow.down.circle.fill"
        case .skipped: return "minus.circle"
        case .added: return "plus.circle.fill"
        }
    }

    private func color(_ status: StrengthPlanComparison.Status) -> Color {
        switch status {
        case .asPlanned, .beyond: return KXColor.success
        case .short: return KXColor.warning
        case .skipped: return KXColor.inkTertiary
        case .added: return KXColor.lift
        }
    }

    private func label(_ status: StrengthPlanComparison.Status) -> String {
        switch status {
        case .asPlanned: return "As planned"
        case .beyond: return "More"
        case .short: return "Less"
        case .skipped: return "Skipped"
        case .added: return "Extra"
        }
    }
}
