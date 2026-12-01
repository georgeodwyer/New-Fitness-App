import SwiftUI
import SwiftData
import Charts
import TrainingEngine

/// Stats → Strength: planned gym sets done, this week and over the last 8 weeks.
struct GymPlanTrendCard: View {
    let workouts: [StrengthLogModel]
    @Query(sort: \PlannedSessionModel.date) private var sessions: [PlannedSessionModel]

    struct Week: Identifiable {
        var id: Date { start }
        var start: Date
        var planned: Int
        var done: Int
        var share: Double { planned > 0 ? Double(done) / Double(planned) : 0 }
    }

    private var weeks: [Week] {
        let calendar = Calendar.kinetix
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now)?.start,
              let first = calendar.date(byAdding: .weekOfYear, value: -7, to: thisWeek) else { return [] }
        let logs = Dictionary(workouts.filter { $0.isFinished && !$0.isSoftDeleted && $0.plannedSessionId != nil }
            .map { ($0.plannedSessionId!, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [Date: Week] = [:]
        for session in sessions where !session.isSoftDeleted && session.date >= first && session.kind.discipline == .strength
            && (session.plan?.isActive ?? true) {
            guard let prescription = session.strengthPrescription, !prescription.exercises.isEmpty,
                  let week = calendar.dateInterval(of: .weekOfYear, for: session.date)?.start else { continue }
            let planned = prescription.exercises.reduce(0) { $0 + $1.sets }
            var done = 0
            if let log = logs[session.id] {
                let sets = log.orderedSets.map {
                    DoneSet(exerciseOrder: $0.exerciseOrder, name: $0.exerciseName, weightKg: $0.actualWeightKg,
                            reps: $0.actualReps, completed: $0.isCompleted)
                }
                done = StrengthPlanComparison.compare(planned: prescription.exercises, done: sets).setsDone
            }
            result[week, default: Week(start: week, planned: 0, done: 0)].planned += planned
            result[week, default: Week(start: week, planned: 0, done: 0)].done += done
        }
        return result.values.sorted { $0.start < $1.start }
    }

    var body: some View {
        let all = self.weeks
        if let current = all.last, all.contains(where: { $0.planned > 0 }) {
            VStack(alignment: .leading, spacing: KXSpacing.md) {
                KXSectionHeader("Gym sets vs plan", subtitle: "This week: \(current.done) of \(current.planned) planned sets")
                Chart(all) { week in
                    BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Done", min(week.share, 1) * 100))
                        .foregroundStyle(week.start == current.start ? KXColor.lift : KXColor.lift.opacity(0.45))
                        .cornerRadius(4)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 140)
                .accessibilityLabel("Planned gym sets done each week")
                let past = all.dropLast().filter { $0.planned > 0 }
                if !past.isEmpty {
                    let average = past.reduce(0) { $0 + $1.share } / Double(past.count)
                    Text("Average over the last \(past.count) week\(past.count == 1 ? "" : "s"): \(Int((average * 100).rounded()))% of planned sets.")
                        .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                }
            }
            .kxCard()
            .accessibilityIdentifier("stats.gymVsPlan")
        }
    }
}
