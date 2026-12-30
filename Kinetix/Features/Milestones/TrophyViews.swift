import SwiftUI
import TrainingEngine

/// Trophy colours, fixed (they're also drawn into share images): each milestone family has its
/// own medal, and bests have theirs.
enum TrophyColor {
    static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// Light, main and dark shades for a medal.
    static func medal(_ family: Milestones.Family) -> (light: Color, main: Color, dark: Color) {
        switch family {
        case .distance: return (hex(0xF2FF9E), hex(0xD6FF3D), hex(0x8FB300))
        case .time: return (hex(0xA8EDFF), hex(0x3BD3FF), hex(0x0E7FA6))
        case .lift: return (hex(0xFFB8D6), hex(0xFF5FA2), hex(0xB8306A))
        case .training: return (hex(0xFFCB9E), hex(0xFF8A3D), hex(0xB85418))
        }
    }

    static func accent(_ trophy: Trophy) -> Color {
        switch trophy {
        case .milestone(let earned): return medal(earned.milestone.family).main
        case .best(let best):
            switch best.kind {
            case .distance: return CardColor.warn
            case .longestRun: return CardColor.run
            case .lift: return CardColor.lift
            }
        }
    }
}

/// A round medal: shaded disc, ring and the milestone's text. Locked ones are a dashed outline.
struct MedalView: View {
    let milestone: Milestones.Milestone
    var size: CGFloat = 170
    var earned = true

    var body: some View {
        let shades = TrophyColor.medal(milestone.family)
        ZStack {
            if earned {
                Circle().stroke(shades.main.opacity(0.3), lineWidth: size * 0.012)
                Circle()
                    .fill(RadialGradient(colors: [shades.light, shades.main, shades.dark], center: UnitPoint(x: 0.38, y: 0.32),
                                         startRadius: 0, endRadius: size * 0.5))
                    .padding(size * 0.07)
                    .shadow(color: shades.main.opacity(0.45), radius: size * 0.1)
                Circle()
                    .strokeBorder(CardColor.onVolt.opacity(0.22), style: StrokeStyle(lineWidth: max(1, size * 0.012), dash: [size * 0.02, size * 0.025]))
                    .padding(size * 0.13)
            } else {
                Circle().strokeBorder(Color.gray.opacity(0.45), style: StrokeStyle(lineWidth: max(1.5, size * 0.02), dash: [size * 0.05, size * 0.04]))
                    .padding(size * 0.07)
            }
            VStack(spacing: size * 0.01) {
                Text(milestone.medal)
                    .font(CardFont.condensed(size * (milestone.medal.count > 5 ? 0.17 : 0.27)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(milestone.medalCaption)
                    .font(CardFont.label(size * 0.065))
                    .tracking(size * 0.012)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(earned ? CardColor.onVolt : Color.gray)
            .padding(.horizontal, size * 0.2)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(earned ? "\(milestone.title) medal" : "\(milestone.title), not earned yet")
    }
}

/// Confetti falling from the top for a few seconds, in the app's colours.
struct ConfettiView: View {
    var duration: Double = 3.2
    @State private var start = Date()
    private let pieces: [Piece] = (0..<70).map { _ in Piece() }
    private static let colours = [CardColor.volt, CardColor.run, CardColor.lift, CardColor.good, CardColor.warn]

    struct Piece {
        let x = Double.random(in: 0...1)
        let delay = Double.random(in: 0...0.8)
        let speed = Double.random(in: 0.45...0.8)
        let spin = Double.random(in: -6...6)
        let sway = Double.random(in: 10...35)
        let size = CGSize(width: Double.random(in: 5...8), height: Double.random(in: 9...15))
        let colour = Int.random(in: 0..<5)
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let elapsed = timeline.date.timeIntervalSince(start)
                guard elapsed < duration + 1 else { return }
                for piece in pieces {
                    let t = elapsed - piece.delay
                    guard t > 0 else { continue }
                    let y = -20 + t * piece.speed * size.height
                    guard y < size.height + 20 else { continue }
                    let x = piece.x * size.width + sin(t * 3 + piece.x * 10) * piece.sway
                    let fade = min(1, max(0, (duration + 0.5 - elapsed)))
                    var copy = context
                    copy.opacity = fade
                    copy.translateBy(x: x, y: y)
                    copy.rotate(by: .radians(t * piece.spin))
                    let rect = CGRect(x: -piece.size.width / 2, y: -piece.size.height / 2, width: piece.size.width, height: piece.size.height)
                    copy.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Self.colours[piece.colour]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { start = Date() }
    }
}

/// What a trophy shows, worked out once for screens and share cards.
struct TrophyContent {
    var trophy: Trophy
    /// Headline words, e.g. ["FIRST", "10K"] or ["NEW PB", "5K"].
    var headline: [String]
    /// The big number: "52:18", "21:42", "100 kg × 3".
    var value: String
    /// "▼ 0:38 faster", "+5 kg" (bests only).
    var improvement: String?
    /// The milestone's detail or the best's previous: "10.04 km in 52:18", "Was 22:20".
    var detail: String
    var date: Date
    var stats: [(label: String, value: String)]
    var accent: Color
    var milestone: Milestones.Milestone?

    init(_ trophy: Trophy, units: UnitSystem) {
        self.trophy = trophy
        date = trophy.date
        accent = TrophyColor.accent(trophy)
        switch trophy {
        case .milestone(let earned):
            milestone = earned.milestone
            headline = earned.milestone.title.uppercased().split(separator: " ", maxSplits: 1).map(String.init)
            // The time or weight from the detail ("10.04 km in 52:18" → "52:18").
            let parts = earned.detail.components(separatedBy: " in ")
            let shown = parts.count == 2 ? parts[1] : (earned.detail.components(separatedBy: " within ").first ?? earned.detail)
            value = shown
            improvement = nil
            detail = earned.detail
            var list: [(label: String, value: String)] = [("Achieved", shown), ("Date", trophy.date.formatted(.dateTime.day().month(.twoDigits)))]
            if parts.count == 2 { list.insert(("Distance", parts[0]), at: 0) }
            stats = list
        case .best(let best):
            milestone = nil
            switch best.kind {
            case .distance: headline = ["NEW PB", best.name.uppercased()]
            case .longestRun: headline = ["LONGEST", "RUN EVER"]
            case .lift: headline = ["NEW PB", best.name.uppercased()]
            }
            let shown = best.valueText(units: units)
            let better = best.improvementText(units: units)
            value = shown
            if case .distance = best.kind {
                improvement = better.map { "\($0) faster" }
            } else {
                improvement = better
            }
            detail = best.previousText(units: units).map { "Was \($0)" } ?? "Your first one"
            let label: String
            switch best.kind {
            case .distance: label = "Time"
            case .longestRun: label = "Distance"
            case .lift: label = "Weight"
            }
            var list: [(label: String, value: String)] = [(label, shown)]
            if case .distance(let distance) = best.kind {
                list.append(("Pace", DisplayFormat(units: units).pace(Pace(secondsPerKm: best.value / distance.meters * 1000))))
            }
            if let better { list.append(("Better by", better)) }
            stats = list
        }
    }
}
