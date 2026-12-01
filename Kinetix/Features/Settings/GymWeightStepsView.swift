import SwiftUI
import TrainingEngine

/// Settings → Gym weight steps: how much your gym's dumbbells, plates and stacks go up by, so
/// suggestions and the + / − buttons land on weights you can actually pick up.
struct GymWeightStepsView: View {
    let units: UnitSystem
    @State private var prefs = GymPreferences.shared

    var body: some View {
        List {
            Section {
                ForEach(GymPreferences.kits, id: \.self) { kit in
                    Picker(selection: binding(kit)) {
                        Text("Usual (\(text(GymPreferences.defaultStepKg(kit, units: units))))").tag(Double?.none)
                        ForEach(GymPreferences.stepChoices(units: units), id: \.self) { value in
                            Text(label(value)).tag(Double?.some(kg(value)))
                        }
                    } label: {
                        Label(name(kit), systemImage: symbol(kit))
                    }
                    .accessibilityIdentifier("settings.step.\(kit.rawValue)")
                }
            } footer: {
                Text("Kinetix adds one step when you're ready to go up, and rounds lighter weeks to it. To change one exercise only (a cable stack with small add-on plates, say), tap ••• on that exercise in a workout.")
            }
        }
        .navigationTitle("Gym weight steps")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(_ kit: ExerciseLoading) -> Binding<Double?> {
        Binding(get: { prefs.step(forKit: kit.rawValue) }, set: { prefs.setStep($0, forKit: kit.rawValue) })
    }

    private func kg(_ value: Double) -> Double { units == .metric ? value : Units.lbToKg(value) }

    private func label(_ value: Double) -> String {
        units == .metric ? "\(Units.formatWeight(kg: value, units: .metric)) kg" : "\(Int(value)) lb"
    }

    private func text(_ kg: Double) -> String {
        units == .metric ? "\(Units.formatWeight(kg: kg, units: .metric)) kg" : "\(Int(Units.kgToLb(kg).rounded())) lb"
    }

    private func name(_ kit: ExerciseLoading) -> String {
        switch kit {
        case .dumbbell: return "Dumbbells"
        case .barbell: return "Barbell plates"
        case .machine: return "Machines and cables"
        case .bodyweight: return "Bodyweight"
        }
    }

    private func symbol(_ kit: ExerciseLoading) -> String {
        switch kit {
        case .dumbbell: return "dumbbell.fill"
        case .barbell: return "figure.strengthtraining.traditional"
        case .machine: return "gearshape.2"
        case .bodyweight: return "figure.core.training"
        }
    }
}
