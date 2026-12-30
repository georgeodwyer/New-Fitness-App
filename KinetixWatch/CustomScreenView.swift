import SwiftUI
import WatchKit
import TrainingEngine

/// A run screen the runner built on their phone: a layout of metric slots. When the screen has
/// just one pace, tapping it cycles current → split → average pace (remembered per screen).
struct CustomScreenView: View {
    let screen: WatchScreen
    let input: WatchMetricInputs
    @AppStorage private var paceSteps: Int

    init(screen: WatchScreen, input: WatchMetricInputs) {
        self.screen = screen
        self.input = input
        _paceSteps = AppStorage(wrappedValue: 0, "watch.paceCycle.\(screen.id.uuidString)")
    }

    /// The one slot showing a cycling pace, if there's exactly one.
    private var cyclingIndex: Int? {
        let indices = screen.slots.indices.filter { WatchMetric.cyclingPaces.contains(screen.slots[$0]) }
        return indices.count == 1 ? indices[0] : nil
    }

    private var slots: [WatchMetric] {
        screen.slots.enumerated().map { index, metric in index == cyclingIndex ? metric.cycled(by: paceSteps) : metric }
    }

    var body: some View {
        let slots = self.slots
        VStack(spacing: 5) {
            switch screen.layout {
            case .one:
                Spacer(minLength: 0)
                tappable(0) { hero(slots[0], size: 72, centred: true) }
                Spacer(minLength: 0)
            case .oneTwo:
                tappable(0) { hero(slots[0], size: 58) }
                Spacer(minLength: 0)
                HStack(spacing: 5) { tappable(1) { cell(slots[1]) }; tappable(2) { cell(slots[2]) } }
            case .oneFour:
                tappable(0) { hero(slots[0], size: 52) }
                HStack(spacing: 5) { tappable(1) { cell(slots[1]) }; tappable(2) { cell(slots[2]) } }
                HStack(spacing: 5) { tappable(3) { cell(slots[3]) }; tappable(4) { cell(slots[4]) } }
            case .threeRows:
                ForEach(0..<3, id: \.self) { index in tappable(index) { cell(slots[index], size: 32) } }
            case .sixSmall:
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 5) { tappable(row * 2) { cell(slots[row * 2], size: 23) }; tappable(row * 2 + 1) { cell(slots[row * 2 + 1], size: 23) } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
    }

    /// The cycling pace slot taps on to the next pace, with a click; others are left alone.
    @ViewBuilder
    private func tappable<Content: View>(_ index: Int, @ViewBuilder _ content: () -> Content) -> some View {
        if index == cyclingIndex {
            content()
                .contentShape(Rectangle())
                .onTapGesture {
                    paceSteps = (paceSteps + 1) % WatchMetric.cyclingPaces.count
                    WKInterfaceDevice.current().play(.click)
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows the next pace: current, split or average")
        } else {
            content()
        }
    }

    /// The big number at the top.
    private func hero(_ metric: WatchMetric, size: CGFloat, centred: Bool = false) -> some View {
        let reading = metric.reading(input)
        return VStack(alignment: centred ? .center : .leading, spacing: 0) {
            WatchOverline(metric.label(units: input.units))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(reading.value)
                    .font(WatchFont.number(reading.isText ? size * 0.5 : size))
                    .foregroundStyle(WatchColor.tone(reading.tone))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !reading.unit.isEmpty && !centred {
                    Text(reading.unit.uppercased()).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
                }
            }
            if centred && !reading.unit.isEmpty {
                Text(reading.unit.uppercased()).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary)
            }
            if let zone = reading.zone { WatchZoneBar(zone: zone) }
        }
        .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
    }

    /// A smaller slot in a rounded box.
    private func cell(_ metric: WatchMetric, size: CGFloat = 26) -> some View {
        let reading = metric.reading(input)
        return VStack(alignment: .leading, spacing: 0) {
            WatchOverline(metric.label(units: input.units))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(reading.value)
                    .font(WatchFont.number(reading.isText ? min(size, 17) : size))
                    .foregroundStyle(WatchColor.tone(reading.tone))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !reading.unit.isEmpty && !reading.isText {
                    Text(reading.unit.uppercased()).font(WatchFont.unit).foregroundStyle(WatchColor.inkSecondary).lineLimit(1)
                }
            }
            if let zone = reading.zone { WatchZoneBar(zone: zone) }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(WatchColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}
