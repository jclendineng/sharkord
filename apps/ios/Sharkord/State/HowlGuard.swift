import Foundation

// turns someone's sound down when it goes around in circles: two devices close together, each
// playing the other's mic back into it, louder on every round. no echo canceller stops that, each
// only knows its own speaker. a howl sits at full level without a break, which speech never does.
// this mic is not asked, the canceller often keeps it silent while the howl plays
nonisolated struct HowlGuard {
    // how often to add a reading
    static let interval = Duration.milliseconds(100)

    // in decibels. over two seconds simulated howls never fell under -3, and speech always under -7
    private static let loud = -5.0
    // in readings
    private static let patience = 20
    // how long until a step is taken back, the devices may have been moved apart
    private static let calm = 300
    private static let step = 0.5
    private static let lowest = 0.1

    // what their sound is played at, on top of the volume in settings
    private(set) var gain = 1.0

    private var lastReading: (energy: Double, duration: Double)?
    private var loudFor = 0
    private var calmFor = 0

    // webrtc's running totals for what was played of theirs. it measures after the volume, which
    // is taken out again so the guard hears what they sent
    mutating func add(totalEnergy: Double, totalDuration: Double, volume: Double) {
        defer {
            lastReading = (totalEnergy, totalDuration)
        }

        guard let lastReading, totalDuration > lastReading.duration, volume > 0 else {
            return
        }

        let energy = (totalEnergy - lastReading.energy) / (totalDuration - lastReading.duration) / (volume * volume)
        let isLoud = 10 * log10(max(energy, 0.000_000_1)) > Self.loud

        loudFor = isLoud ? loudFor + 1 : 0
        calmFor += 1

        if loudFor >= Self.patience {
            gain = max(gain * Self.step, Self.lowest)
            loudFor = 0
            calmFor = 0
        } else if calmFor >= Self.calm, gain < 1 {
            gain = min(gain / Self.step, 1)
            calmFor = 0
        }
    }
}
