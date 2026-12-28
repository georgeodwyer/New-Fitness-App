import SwiftUI
import WatchKit
import AVFoundation
import TrainingEngine

/// Which way the Digital Crown was turned.
enum CrownDirection: Equatable {
    case forward, back
}

/// A firm turn of the Digital Crown in one go triggers an action: forward one thing, back
/// another (or nothing). A ring fills as it turns, and it beeps when it triggers. How far
/// and how fast it must turn comes from the sensitivity set on the iPhone, so a sleeve
/// rubbing the crown never counts.
struct CrownGesture: ViewModifier {
    let settings: WatchControlSettings
    let isEnabled: Bool
    /// The symbol for each direction's action, or nil if that way does nothing.
    let symbol: (CrownDirection) -> String?
    let tint: (CrownDirection) -> Color
    let action: (CrownDirection) -> Void

    @State private var crownValue = 0.0
    @State private var lastCrownValue = 0.0
    @State private var crownTurned = 0.0
    @State private var crownLocked = false
    @State private var lastCrownMove = Date.distantPast
    /// When the current turn began: it must reach the threshold within the sensitivity's window.
    @State private var crownStartedAt = Date.distantPast
    @FocusState private var focused: Bool

    /// Crown value per full turn at `.medium` sensitivity. A best estimate: if a turn feels
    /// too light or too stiff on a real watch, change this.
    static let crownUnitsPerTurn = 2.0
    /// Turning the crown up (away from the wrist) raises its value: that's "forward". Flip
    /// this if the directions feel the wrong way round on a real watch.
    static let forwardIsIncreasing = true

    private var threshold: Double { settings.crownTurnsNeeded * Self.crownUnitsPerTurn }
    private var progress: Double { min(abs(crownTurned) / threshold, 1) }
    private var turning: CrownDirection { direction(of: crownTurned) }

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .digitalCrownRotation($crownValue, from: -1_000_000, through: 1_000_000, by: nil, sensitivity: .medium,
                                  isContinuous: false, isHapticFeedbackEnabled: false)
            .onChange(of: crownValue) { _, value in moved(to: value) }
            .onAppear { focused = true }
            .overlay { ring }
    }

    private func direction(of delta: Double) -> CrownDirection {
        (delta > 0) == Self.forwardIsIncreasing ? .forward : .back
    }

    /// Adds up a turn in one direction; reversing starts again. Reaching the threshold runs
    /// that direction's action once, then the crown must stop before it can trigger again.
    private func moved(to value: Double) {
        let delta = value - lastCrownValue
        lastCrownValue = value
        // A pause in turning starts a new gesture (and allows another trigger).
        let now = Date()
        if now.timeIntervalSince(lastCrownMove) > 0.4 { idle() }
        lastCrownMove = now
        scheduleReset(after: now)
        guard settings.crown != .off, isEnabled, !crownLocked, delta != 0, symbol(direction(of: delta)) != nil else { return }
        let sameWay = crownTurned != 0 && (crownTurned > 0) == (delta > 0)
        if sameWay && now.timeIntervalSince(crownStartedAt) <= settings.crownWindowSeconds {
            crownTurned += delta
        } else {
            // A new turn (or one too slow to count, like a sleeve rubbing): start again.
            crownTurned = delta
            crownStartedAt = now
        }
        if abs(crownTurned) >= threshold {
            let way = direction(of: crownTurned)
            crownLocked = true
            crownTurned = 0
            WatchBeep.play(way)
            action(way)
        }
    }

    private func idle() {
        crownTurned = 0
        crownLocked = false
    }

    /// Hides the part-filled ring once the crown has stopped.
    private func scheduleReset(after moment: Date) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if lastCrownMove == moment { idle() }
        }
    }

    /// Fills as the crown turns, so it's clear how far to go.
    @ViewBuilder
    private var ring: some View {
        if progress > 0.15, let name = symbol(turning) {
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 6)
                Circle().trim(from: 0, to: progress)
                    .stroke(tint(turning), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: name).font(.title2)
            }
            .frame(width: 70, height: 70)
            .padding(8)
            .background(.black.opacity(0.75), in: Circle())
            .allowsHitTesting(false)
        }
    }
}

/// A short beep from the watch (or AirPods) when the crown triggers: two quick high beeps
/// going forward, one lower beep going back. Made on the fly, so there's no sound file.
@MainActor
enum WatchBeep {
    private static let engine = AVAudioEngine()
    private static let player = AVAudioPlayerNode()
    private static var isSetUp = false
    private static let sampleRate = 44_100.0

    static func play(_ direction: CrownDirection) {
        let tones: [(hertz: Double, seconds: Double)] = direction == .forward
            ? [(1_320, 0.07), (0, 0.05), (1_320, 0.07)]
            : [(660, 0.16)]
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = buffer(tones, format: format) else { return }
        do {
            if !isSetUp {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                isSetUp = true
            }
            let session = AVAudioSession.sharedInstance()
            if session.category != .playback {
                try session.setCategory(.playback, mode: .voicePrompt)
            }
            try session.setActive(true)
            if !engine.isRunning { try engine.start() }
            player.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !player.isPlaying { player.play() }
        } catch {
            // No sound this time; the wrist tap still happens.
        }
    }

    /// Sine tones (0 Hz = silence), each faded in and out so they don't click.
    private static func buffer(_ tones: [(hertz: Double, seconds: Double)], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = tones.reduce(0) { $0 + Int($1.seconds * sampleRate) }
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        var index = 0
        for tone in tones {
            let count = Int(tone.seconds * sampleRate)
            let fade = max(Int(0.008 * sampleRate), 1)
            for frame in 0..<count {
                let envelope = min(1, Double(frame) / Double(fade), Double(count - frame) / Double(fade))
                let value = tone.hertz > 0 ? sin(2 * .pi * tone.hertz * Double(frame) / sampleRate) * 0.6 * envelope : 0
                samples[index] = Float(value)
                index += 1
            }
        }
        return buffer
    }
}
