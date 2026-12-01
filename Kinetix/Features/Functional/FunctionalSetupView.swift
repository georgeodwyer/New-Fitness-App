import SwiftUI
import SwiftData
import TrainingEngine

/// Workout → Functional: a Hyrox simulation, your saved functional workouts, and the builder.
struct FunctionalSetupView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Query(filter: #Predicate<FunctionalTemplateModel> { $0.deletedAt == nil }, sort: \FunctionalTemplateModel.createdAt, order: .reverse)
    private var templates: [FunctionalTemplateModel]
    @Query(filter: #Predicate<UserProfileModel> { $0.deletedAt == nil }) private var profiles: [UserProfileModel]

    @State private var division: HyroxDivision = .openMen
    @State private var treadmill = false
    @State private var pickedDivision = false
    /// The Hyrox race for the chosen division: kept, not rebuilt on every redraw (a new one
    /// each time made the builder link look new, and the screen redrew itself forever).
    @State private var race = HyroxSimulation.workout(division: .openMen)
    /// Ready-made workouts for the division (kept, like `race`, so they aren't rebuilt each redraw).
    @State private var library = FunctionalLibrary.groups(division: .openMen)
    @State private var openGroups: Set<String> = []
    /// What the builder opens with (opened from here, not rebuilt with the screen).
    @State private var editorTemplate: FunctionalTemplateModel?
    @State private var editorInitial: FunctionalWorkout?
    @State private var showEditor = false

    private var units: UnitSystem { profiles.first?.units ?? UnitPreference.stored }

    /// Most recently used first.
    private var sortedTemplates: [FunctionalTemplateModel] {
        templates.sorted { ($0.lastUsedAt ?? $0.createdAt) > ($1.lastUsedAt ?? $1.createdAt) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KXSpacing.xl) {
                Text("Circuits and Hyrox-style sessions: runs, SkiErg, rower, sled and any gym exercise, done in rounds, intervals, EMOM or AMRAP. Tap Next as you finish each station.")
                    .font(KXFont.callout)
                    .foregroundStyle(KXColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                hyroxCard

                libraryCard

                VStack(alignment: .leading, spacing: KXSpacing.md) {
                    KXSectionHeader("My functional workouts", subtitle: templates.isEmpty ? nil : "Tap to edit · ▶ to start")
                    if sortedTemplates.isEmpty {
                        KXEmptyState(symbol: "bookmark", title: "No saved workouts yet",
                                     message: "Build one (say 4 rounds of 1 km run, 500 m row, 20 wall balls) to start it with one tap.")
                    }
                    ForEach(sortedTemplates) { template in
                        KXSwipeToDelete {
                            withAnimation {
                                template.softDelete()
                                try? context.save()
                            }
                            SyncService.shared.requestSync()
                        } content: {
                            templateRow(template)
                        }
                    }
                    Button {
                        // Made once here, so the builder keeps the same workout while it's open.
                        openEditor(template: nil, initial: FunctionalWorkout(name: "", format: .rounds(3)))
                    } label: {
                        Label("Build a functional workout", systemImage: "plus")
                    }
                    .buttonStyle(.kx(.secondary, fullWidth: true))
                    .accessibilityIdentifier("functional.build")
                }
                .kxCard()
            }
            .padding(KXSpacing.screenMargin)
        }
        .background(KXColor.background.ignoresSafeArea())
        .navigationTitle("Functional")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !pickedDivision else { return }
            pickedDivision = true
            if let saved = profiles.first?.profile.hyroxDivision { division = saved }
            race = HyroxSimulation.workout(division: division, treadmill: treadmill)
            library = FunctionalLibrary.groups(division: division, treadmill: treadmill)
        }
        .onChange(of: division) { _, _ in rebuild() }
        .onChange(of: treadmill) { _, _ in rebuild() }
        // Its own page (not pushed on top of this one): the builder's keyboard redrew this
        // screen in a loop when it was underneath.
        .fullScreenCover(isPresented: $showEditor) {
            NavigationStack {
                FunctionalEditorView(template: editorTemplate, initial: editorInitial)
            }
            .tint(KXColor.accent)
        }
    }

    private func rebuild() {
        race = HyroxSimulation.workout(division: division, treadmill: treadmill)
        library = FunctionalLibrary.groups(division: division, treadmill: treadmill)
    }

    /// Ready-made workouts in groups: start one, or edit a copy to make it yours.
    private var libraryCard: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            KXSectionHeader("Workout library", subtitle: "Weights follow your division above")
            ForEach(library) { group in
                let isOpen = openGroups.contains(group.id)
                Button {
                    withAnimation { if isOpen { openGroups.remove(group.id) } else { openGroups.insert(group.id) } }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                            Text(group.summary).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text("\(group.workouts.count)").font(KXFont.captionEmphasis).foregroundStyle(KXColor.inkTertiary)
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                            .font(KXFont.caption).foregroundStyle(KXColor.inkTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("functional.library.\(group.id)")
                if isOpen {
                    ForEach(group.workouts) { workout in libraryRow(workout) }
                }
            }
        }
        .kxCard()
    }

    private func libraryRow(_ workout: FunctionalWorkout) -> some View {
        HStack(spacing: KXSpacing.md) {
            Button {
                openEditor(template: nil, initial: FunctionalWorkout(name: workout.name, format: workout.format, stations: workout.stations))
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                    Text("\(workout.summary) · about \(Int(workout.estimatedMinutes)) min").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    Text(workout.stations.map(\.title).joined(separator: ", "))
                        .font(KXFont.caption).foregroundStyle(KXColor.inkTertiary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit a copy")
            Button {
                start(workout, templateId: nil)
            } label: {
                Image(systemName: "play.fill")
                    .foregroundStyle(KXColor.onAccent)
                    .frame(width: 44, height: 44)
                    .background(KXColor.accent, in: Circle())
            }
            .accessibilityLabel("Start \(workout.name)")
        }
        .padding(KXSpacing.md)
        .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
    }

    private func openEditor(template: FunctionalTemplateModel?, initial: FunctionalWorkout?) {
        editorTemplate = template
        editorInitial = initial
        showEditor = true
    }

    private var hyroxCard: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            HStack {
                Image(systemName: "flag.checkered")
                    .foregroundStyle(KXColor.functional)
                    .frame(width: 36, height: 36)
                    .background(KXColor.functional.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hyrox simulation").font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                    Text("8 × 1 km run + station, race order").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                }
                Spacer()
            }
            Picker("Division", selection: $division) {
                ForEach(HyroxDivision.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(KXColor.ink)
            Toggle("Runs on a treadmill", isOn: $treadmill)
                .font(KXFont.callout)
                .tint(KXColor.accent)
            Text(race.stations.filter { $0.kind != .run }.map { station in
                station.weightKg.map { "\(station.name) \(DisplayFormat(units: units).weight($0))" } ?? station.name
            }.joined(separator: " · "))
                .font(KXFont.caption)
                .foregroundStyle(KXColor.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: KXSpacing.sm) {
                Button {
                    start(race, templateId: nil)
                } label: {
                    Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.kx(.primary, fullWidth: true))
                .accessibilityIdentifier("functional.hyrox.start")
                Button {
                    openEditor(template: nil, initial: FunctionalWorkout(name: "My Hyrox simulation", format: race.format,
                                                                         stations: race.stations))
                } label: {
                    Label("Edit a copy", systemImage: "square.on.square").frame(maxWidth: .infinity)
                }
                .buttonStyle(.kx(.outlined, fullWidth: true))
            }
        }
        .kxCard()
    }

    private func templateRow(_ template: FunctionalTemplateModel) -> some View {
        let workout = template.workout
        return HStack(spacing: KXSpacing.md) {
            Button {
                openEditor(template: template, initial: nil)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                    Text(workout.summary).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    Text(workout.stations.map(\.title).joined(separator: ", "))
                        .font(KXFont.caption).foregroundStyle(KXColor.inkTertiary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                start(workout, templateId: template.id)
            } label: {
                Image(systemName: "play.fill")
                    .foregroundStyle(KXColor.onAccent)
                    .frame(width: 44, height: 44)
                    .background(KXColor.accent, in: Circle())
            }
            .accessibilityLabel("Start \(workout.name)")
            .disabled(workout.stations.isEmpty)
        }
        .padding(KXSpacing.md)
        .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: KXRadius.sm, style: .continuous))
    }

    private func start(_ workout: FunctionalWorkout, templateId: UUID?) {
        guard !workout.stations.isEmpty else { return }
        router.start(ActiveSession(id: UUID(), kind: .crossTraining, title: workout.name, functional: workout,
                                   functionalTemplateId: templateId))
    }
}
