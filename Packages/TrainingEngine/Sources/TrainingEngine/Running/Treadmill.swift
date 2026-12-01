import Foundation

// Treadmill runs: no GPS, so distance comes from the phone's step counter, the watch or the
// speed set on the treadmill. At the end the runner can type in what the treadmill showed and
// the whole run is scaled to match.

extension RunSummary {
    /// The run with its distance corrected to `meters` (what the treadmill said). Splits are
    /// worked out again along the same timeline; steps and laps are scaled.
    public func correctedDistance(to meters: Double, units: UnitSystem) -> RunSummary {
        guard meters > 0, distanceMeters > 0, abs(meters - distanceMeters) > 1 else { return self }
        let factor = meters / distanceMeters
        let unit = units == .metric ? 1000.0 : Units.metersPerMile

        // The timeline (time, distance) at each old split, scaled.
        var points: [(time: Double, distance: Double)] = [(0, 0)]
        var time = 0.0
        for (index, split) in splits.enumerated() {
            time += split.durationSeconds
            points.append((time, Double(index + 1) * unit * factor))
        }
        points.append((durationSeconds, meters))
        let newSplits = Self.splits(along: points, total: meters, unit: unit, old: splits)

        var copy = self
        copy.distanceMeters = meters
        copy.averagePace = durationSeconds > 0 ? Pace(secondsPerKm: durationSeconds / meters * 1000) : nil
        copy.splits = newSplits
        copy.segments = segments.map { result in
            var result = result
            result.distanceMeters *= factor
            result.averagePace = result.distanceMeters > 0 ? Pace(secondsPerKm: result.durationSeconds / result.distanceMeters * 1000) : nil
            return result
        }
        copy.laps = laps?.map { lap in
            var lap = lap
            lap.distanceMeters *= factor
            return lap
        }
        return copy
    }

    /// Treadmill: the speed each part was really run at (nil keeps what was measured), e.g. a
    /// warm-up done slower than planned. Each part's distance becomes speed × time, and the
    /// run's distance, pace, splits and time on target follow.
    public func correctedSpeeds(_ speedsKmh: [Double?], units: UnitSystem) -> RunSummary {
        guard !segments.isEmpty, speedsKmh.contains(where: { ($0 ?? 0) > 0 }) else { return self }
        let unit = units == .metric ? 1000.0 : Units.metersPerMile
        var copy = self
        copy.segments = segments.enumerated().map { index, result in
            var result = result
            guard index < speedsKmh.count, let kmh = speedsKmh[index], kmh > 0, result.durationSeconds > 0 else { return result }
            result.distanceMeters = kmh / 3.6 * result.durationSeconds
            result.averagePace = Pace(secondsPerKm: result.durationSeconds / result.distanceMeters * 1000)
            if let target = result.segment.targetPace, result.segment.paceIsGuide != true, let pace = result.averagePace {
                result.secondsMeasured = result.durationSeconds
                result.secondsInTarget = target.position(of: pace) == .onTarget ? result.durationSeconds : 0
            }
            return result
        }
        // Time outside the parts (if any) keeps its measured distance.
        let otherMeters = max(0, distanceMeters - segments.reduce(0) { $0 + $1.distanceMeters })
        let total = copy.segments.reduce(0) { $0 + $1.distanceMeters } + otherMeters
        guard total > 0 else { return self }
        var points: [(time: Double, distance: Double)] = [(0, 0)]
        for result in copy.segments {
            let last = points[points.count - 1]
            points.append((last.time + result.durationSeconds, last.distance + result.distanceMeters))
        }
        points.append((max(durationSeconds, points[points.count - 1].time), total))
        copy.distanceMeters = total
        copy.averagePace = durationSeconds > 0 ? Pace(secondsPerKm: durationSeconds / total * 1000) : nil
        copy.splits = Self.splits(along: points, total: total, unit: unit, old: splits)
        for (old, new) in zip(segments, copy.segments) {
            copy.timeInTargetSeconds += new.secondsInTarget - old.secondsInTarget
            copy.targetedSeconds += new.secondsMeasured - old.secondsMeasured
        }
        copy.timeInTargetSeconds = max(0, copy.timeInTargetSeconds)
        copy.targetedSeconds = max(0, copy.targetedSeconds)
        let factor = distanceMeters > 0 ? total / distanceMeters : 1
        copy.laps = laps?.map { lap in
            var lap = lap
            lap.distanceMeters *= factor
            return lap
        }
        return copy
    }

    /// Whole-km (or mile) splits along a (time, distance) timeline, keeping each old split's heart rate.
    static func splits(along points: [(time: Double, distance: Double)], total meters: Double, unit: Double, old splits: [Split]) -> [Split] {
        func timeAt(_ distance: Double) -> Double? {
            for (a, b) in zip(points, points.dropFirst()) where distance <= b.distance && b.distance > a.distance {
                return a.time + (distance - a.distance) / (b.distance - a.distance) * (b.time - a.time)
            }
            return nil
        }
        var newSplits: [Split] = []
        var previous = 0.0
        var k = 1
        while Double(k) * unit <= meters, let at = timeAt(Double(k) * unit) {
            let duration = at - previous
            let old = splits.isEmpty ? nil : splits[min(k - 1, splits.count - 1)]
            newSplits.append(Split(index: k, durationSeconds: duration, pace: Pace(secondsPerKm: duration / unit * 1000),
                                   averagePace: Pace(secondsPerKm: at / (Double(k) * unit) * 1000), averageHeartRate: old?.averageHeartRate))
            previous = at
            k += 1
        }
        return newSplits
    }
}

extension PaceRange {
    /// The treadmill speed for this pace range (its middle), km/h.
    public var treadmillKilometresPerHour: Double {
        Pace(secondsPerKm: (fastest.secondsPerKm + slowest.secondsPerKm) / 2).kilometresPerHour
    }
}

public enum TreadmillSpeed {
    /// "15.0 km/h" or "9.3 mph".
    public static func text(kilometresPerHour: Double, units: UnitSystem) -> String {
        units == .imperial ? String(format: "%.1f mph", kilometresPerHour / 1.609344) : String(format: "%.1f km/h", kilometresPerHour)
    }

    /// Spoken: "15 kilometres an hour", "9.5 miles an hour".
    public static func spoken(kilometresPerHour: Double, units: UnitSystem) -> String {
        let value = units == .imperial ? kilometresPerHour / 1.609344 : kilometresPerHour
        let rounded = (value * 10).rounded() / 10
        let number = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return "\(number) \(units == .imperial ? "miles" : "kilometres") an hour"
    }
}

/// Hill reps on a treadmill, for when there's no hill nearby: an incline and a speed that give
/// about the same hard effort.
public enum HillOnTreadmill {
    /// An uphill rep (run by effort, so no pace target).
    public static func isHillRep(_ segment: RunSegment) -> Bool {
        segment.kind == .work && segment.targetPace == nil && (segment.label?.lowercased().hasPrefix("hill") ?? false)
    }

    public static func hasHillReps(_ structure: RunStructure?) -> Bool {
        structure?.segments.contains(where: isHillRep) ?? false
    }

    /// Shorter reps go steeper: 8% up to 45 s, 6% up to 2 minutes, 5% for longer.
    public static func inclinePercent(for segment: RunSegment) -> Double {
        let seconds: Double
        switch segment.length {
        case .duration(let value): seconds = value
        case .distance(let meters): seconds = meters / 4
        }
        return seconds <= 45 ? 8 : seconds <= 120 ? 6 : 5
    }

    /// Hard effort on the incline: about threshold pace, about 12 s/km slower for each 1% of
    /// incline, to the nearest 0.5 km/h.
    public static func speedKmh(for segment: RunSegment, thresholdPace: Pace) -> Double {
        let pace = Pace(secondsPerKm: thresholdPace.secondsPerKm + 12 * inclinePercent(for: segment))
        return max(5, (pace.kilometresPerHour * 2).rounded() / 2)
    }

    /// The incline to go back to between reps and on easy parts.
    public static let flatPercent = 1.0
}
