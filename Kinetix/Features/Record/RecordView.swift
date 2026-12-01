import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import TrainingEngine

/// The Workout tab: start a run, a gym session or a functional workout without a plan, from scratch or from a saved
/// workout, and build your own run and gym workouts (for your plan, or just to use). Recorded sessions count towards training load like planned ones.
struct RecordView: View {
    @Query(filter: #Predicate<RunTemplateModel> { $0.deletedAt == nil }, sort: \RunTemplateModel.createdAt, order: .reverse)
    private var templates: [RunTemplateModel]
    @Query(filter: #Predicate<UserProfileModel> { $0.deletedAt == nil }) private var profiles: [UserProfileModel]
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<RouteModel> { $0.deletedAt == nil }, sort: \RouteModel.createdAt, order: .reverse)
    private var routes: [RouteModel]
    @State private var showImporter = false
    @State private var gymStart: GymStartRequest?
    @State private var showHealthNotice = false
    @State private var showBank = false
    @AppStorage(HealthNotice.key) private var healthNoticeAccepted = false
    @State private var importMessage: String?
    @State private var sharingWorkout: CustomRunWorkout?
    @Query(sort: \PlannedSessionModel.date) private var sessions: [PlannedSessionModel]
    @Environment(AppRouter.self) private var router
    /// Saved workouts, the bank and routes fold away under "Your workouts and routes".
    @AppStorage("workout.showMore") private var showMore = false

    /// Today's planned session still to do, for the big button at the top.
    private var todaysSession: PlannedSessionModel? {
        sessions.first {
            !$0.isSoftDeleted && Calendar.kinetix.isDateInToday($0.date) && ($0.plan?.isActive ?? true)
                && ($0.status == .planned || $0.status == .swapped)
        }
    }

    private var units: UnitSystem { profiles.first?.units ?? UnitPreference.stored }
    private var defaultPace: Pace {
        profiles.first.map { PaceZones(profile: $0.profile).typicalPace(for: .easy) } ?? Pace(secondsPerKm: 360)
    }

    /// Most recently used first.
    private var sortedTemplates: [RunTemplateModel] {
        templates.sorted { ($0.lastUsedAt ?? $0.createdAt) > ($1.lastUsedAt ?? $1.createdAt) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KXSpacing.xl) {
                    KXScreenHeader(title: "Workout")
                    TabTourCard(.workout)

                    if let session = todaysSession {
                        Button { router.startPlanned(session, in: context) } label: {
                            HStack(spacing: KXSpacing.md) {
                                Image(systemName: "play.fill")
                                    .font(.title3)
                                    .foregroundStyle(KXColor.onAccent)
                                    .frame(width: 48, height: 48)
                                    .background(KXColor.accent, in: Circle())
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    KXOverline("Today's session")
                                    Text(session.title).font(KXFont.headline).foregroundStyle(KXColor.ink)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(KXColor.inkTertiary).accessibilityHidden(true)
                            }
                            .kxCard(.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("workout.today")
                        KXOverline("Or start something else")
                    }

                    HStack(spacing: KXSpacing.md) {
                        NavigationLink {
                            RunSetupView(initial: nil)
                        } label: {
                            choiceCard(title: "Run", detail: "Free run or a workout with pace targets",
                                       symbol: "figure.run", tint: KXColor.run)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("record.run")

                        NavigationLink {
                            GymSetupView()
                        } label: {
                            choiceCard(title: "Gym", detail: "Your own workouts, sets and weights",
                                       symbol: "dumbbell.fill", tint: KXColor.lift)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("record.gym")
                    }

                    NavigationLink {
                        FunctionalSetupView()
                    } label: {
                        functionalCard
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("record.functional")

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showMore.toggle() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your workouts and routes").font(KXFont.headline).foregroundStyle(KXColor.ink)
                                Text("Saved workouts, the workout bank, building your own and routes")
                                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.down")
                                .foregroundStyle(KXColor.inkTertiary)
                                .rotationEffect(.degrees(showMore ? 180 : 0))
                                .accessibilityHidden(true)
                        }
                        .kxCard(padding: KXSpacing.md)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout.more")
                    // Own gym or own runs: link saved workouts to the plan (shows only for those plans).
                    OwnWorkoutsCard()
                    if showMore {
                        Button {
                            showBank = true
                        } label: {
                            Label("Browse the workout bank", systemImage: "books.vertical")
                                .font(KXFont.captionEmphasis)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.kx(.outlined, fullWidth: true))
                        .accessibilityIdentifier("record.bank")

                        // Build your own: saved here, linked to your plan just above.
                        HStack(spacing: KXSpacing.sm) {
                            NavigationLink {
                                RunSetupView(initial: nil)
                            } label: {
                                Label("Build a run workout", systemImage: "plus")
                                    .font(KXFont.captionEmphasis)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.kx(.outlined, fullWidth: true))
                            .accessibilityIdentifier("workout.buildRun")
                            NavigationLink {
                                GymTemplateEditorView(template: nil)
                            } label: {
                                Label("Build a gym workout", systemImage: "plus")
                                    .font(KXFont.captionEmphasis)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.kx(.outlined, fullWidth: true))
                            .accessibilityIdentifier("workout.buildGym")
                        }

                        VStack(alignment: .leading, spacing: KXSpacing.sm) {
                            HStack {
                                KXOverline("My run workouts")
                                Spacer()
                                if !templates.isEmpty { Text("tap to start · swipe to delete").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary) }
                            }
                            .padding(.horizontal, KXSpacing.xxs)
                            if sortedTemplates.isEmpty {
                                KXEmptyState(symbol: "bookmark", title: "No saved workouts yet",
                                             message: "Build a run (say 2 × 10 min at threshold) and tap \u{201C}Save as template\u{201D} to reuse it.")
                                    .kxCard()
                            }
                            // Each workout in its own card.
                            // Swipe left to delete; press and hold to share.
                            ForEach(sortedTemplates) { template in
                                KXSwipeToDelete {
                                    withAnimation {
                                        template.softDelete()
                                        try? context.save()
                                    }
                                    SyncService.shared.requestSync()
                                } content: {
                                    NavigationLink {
                                        RunSetupView(initial: template)
                                    } label: {
                                        templateRow(template)
                                            .kxCard(padding: KXSpacing.md)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            sharingWorkout = template.workout
                                        } label: {
                                            Label("Share workout", systemImage: "square.and.arrow.up")
                                        }
                                    }
                                }
                            }
                        }

                        routesSection
                    }
                }
                .padding(KXSpacing.screenMargin)
            }
            .background(KXColor.background.ignoresSafeArea())
            .sheet(item: $sharingWorkout) { workout in
                ShareWorkoutSheet(workout: workout, units: units, defaultPace: defaultPace)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.gpx, .xml, .data]) { result in
                importGPX(result)
            }
            // A workout started from the workout bank (an extra session; the full "does this
            // count towards your plan?" flow lives on the Gym screen, and stacking two copies of
            // it froze the app).
            .onChange(of: gymStart) { _, request in
                guard let request else { return }
                if healthNoticeAccepted { startFromBank(request) } else { showHealthNotice = true }
            }
            .fullScreenCover(isPresented: $showBank) {
                NavigationStack {
                    WorkoutBankView { gymStart = $0 }
                }
                .tint(KXColor.accent)
            }
            .sheet(isPresented: $showHealthNotice) {
                HealthNoticeSheet {
                    healthNoticeAccepted = true
                    showHealthNotice = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if let gymStart { startFromBank(gymStart) } }
                }
            }
        }
    }

    private func startFromBank(_ request: GymStartRequest) {
        gymStart = nil
        let log = GymService.start(title: request.title, items: request.items, linkedPlanned: nil, in: context)
        router.start(ActiveSession(id: log.id, kind: .strength(.fullBody), title: log.title, strengthLogId: log.id))
    }

    // MARK: Routes

    private var sortedRoutes: [RouteModel] {
        routes.sorted { ($0.lastUsedAt ?? $0.createdAt) > ($1.lastUsedAt ?? $1.createdAt) }
    }

    private var routesSection: some View {
        VStack(alignment: .leading, spacing: KXSpacing.md) {
            HStack {
                KXOverline("My routes")
                Spacer()
                if !routes.isEmpty { Text("tap to view, edit or run").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary) }
            }
            if routes.isEmpty {
                KXEmptyState(symbol: "map", title: "No routes yet",
                             message: "Plan one on the map (it follows roads and paths), make a loop of any distance, or import a GPX file.")
            }
            ForEach(sortedRoutes) { route in
                NavigationLink {
                    RoutePlannerView(existing: route)
                } label: {
                    routeRow(route)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    ShareLink(item: GPXFile(route: route.route), preview: SharePreview(route.name)) {
                        Label("Export GPX", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        route.softDelete()
                        try? context.save()
                        SyncService.shared.requestSync()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            if let importMessage {
                Label(importMessage, systemImage: "info.circle").font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
            HStack(spacing: KXSpacing.sm) {
                NavigationLink {
                    RoutePlannerView(existing: nil)
                } label: {
                    Label("Plan a route", systemImage: "map")
                }
                .buttonStyle(.kx(.secondary, fullWidth: true))
                .accessibilityIdentifier("record.planRoute")
                Button {
                    showImporter = true
                } label: {
                    Label("Import GPX", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.kx(.outlined, fullWidth: true))
                .accessibilityIdentifier("record.importGPX")
            }
        }
        .kxCard()
    }

    private func routeRow(_ route: RouteModel) -> some View {
        HStack(spacing: KXSpacing.md) {
            RouteShapeThumbnail(path: route.route.path)
                .frame(width: 64, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(route.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink)
                Text(DisplayFormat(units: units).distance(route.distanceMeters)
                     + (route.route.isLoop ? " loop" : "")
                     + (route.followsRoads ? "" : " · straight lines / imported"))
                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(KXFont.caption).foregroundStyle(KXColor.inkTertiary).accessibilityHidden(true)
        }
        .padding(.vertical, KXSpacing.xxs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func importGPX(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            importMessage = "Couldn't read that file."
            return
        }
        let parsed = GPXRoute.parse(text)
        guard parsed.points.count > 1 else {
            importMessage = "That file has no route in it. Pick a .gpx file with a track or route."
            return
        }
        let name = parsed.name ?? url.deletingPathExtension().lastPathComponent
        let model = RouteModel(route: RouteService.imported(name: name, points: parsed.points))
        context.insert(model)
        try? context.save()
        SyncService.shared.requestSync()
        importMessage = "Imported \u{201C}\(name)\u{201D}."
    }

    private func choiceCard(title: String, detail: String, symbol: String, tint: Color, badge: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: KXSpacing.sm) {
            HStack {
                Image(systemName: symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 50, height: 50)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Spacer()
                if let badge { KXChip(text: badge, variant: .outlined) }
            }
            Spacer(minLength: KXSpacing.sm)
            Text(title)
                .font(KXFont.custom(.condensedBold, 30, relativeTo: .title))
                .textCase(.uppercase)
                .foregroundStyle(KXColor.ink)
            Text(detail).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading)
        .padding(KXSpacing.lg)
        .background {
            RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.18), KXColor.surface], startPoint: .topLeading, endPoint: .center))
                .background(KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
        }
        .shadow(color: KXShadow.color, radius: KXShadow.radius, y: KXShadow.y)
        .accessibilityElement(children: .combine)
    }

    /// Functional: a wide card under Run and Gym.
    private var functionalCard: some View {
        HStack(spacing: KXSpacing.md) {
            Image(systemName: "figure.strengthtraining.functional")
                .font(.title2.weight(.semibold))
                .foregroundStyle(KXColor.functional)
                .frame(width: 50, height: 50)
                .background(KXColor.functional.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Functional")
                    .font(KXFont.custom(.condensedBold, 30, relativeTo: .title))
                    .textCase(.uppercase)
                    .foregroundStyle(KXColor.ink)
                Text("Circuits and Hyrox: runs, erg, sled and gym stations")
                    .font(KXFont.caption).foregroundStyle(KXColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(KXFont.caption).foregroundStyle(KXColor.inkTertiary).accessibilityHidden(true)
        }
        .padding(KXSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous)
                .fill(LinearGradient(colors: [KXColor.functional.opacity(0.18), KXColor.surface], startPoint: .topLeading, endPoint: .center))
                .background(KXColor.surface, in: RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
        }
        .shadow(color: KXShadow.color, radius: KXShadow.radius, y: KXShadow.y)
        .accessibilityElement(children: .combine)
    }

    private func templateRow(_ template: RunTemplateModel) -> some View {
        let workout = template.workout
        return VStack(alignment: .leading, spacing: KXSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(workout.name).font(KXFont.bodyEmphasis).foregroundStyle(KXColor.ink).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(KXFont.caption).foregroundStyle(KXColor.inkTertiary).accessibilityHidden(true)
            }
            if let structure = workout.structure, structure.segments.count > 1 {
                SessionStructureBar(structure: structure).frame(height: 10)
            }
            Text(workout.summary(units: units)).font(KXFont.caption).foregroundStyle(KXColor.inkSecondary).lineLimit(2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A route's outline, scaled to fit: a small picture of the shape.
struct RouteShapeThumbnail: View {
    let path: [RouteCoordinate]

    var body: some View {
        GeometryReader { geo in
            let lats = path.map(\.latitude), lons = path.map(\.longitude)
            let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 1
            let minLon = lons.min() ?? 0, maxLon = lons.max() ?? 1
            let span = max(maxLat - minLat, (maxLon - minLon) * 0.65, 0.00001)
            let inset: CGFloat = 8
            let size = min(geo.size.width, geo.size.height) - inset * 2
            Path { line in
                for (index, point) in path.enumerated() {
                    let x = inset + (geo.size.width - size) / 2 - inset + CGFloat((point.longitude - minLon) * 0.65 / span) * size
                    let y = inset + (geo.size.height - size) / 2 - inset + CGFloat((maxLat - point.latitude) / span) * size
                    let p = CGPoint(x: x, y: y)
                    if index == 0 { line.move(to: p) } else { line.addLine(to: p) }
                }
            }
            .stroke(KXColor.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .background(KXColor.surfaceTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}
