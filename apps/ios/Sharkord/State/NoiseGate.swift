import Foundation

// sends the mic only while it is louder than a threshold, the way the web client's noise gate
// worklet does (noise-gate-processor.js), with its hold and fade. it runs on the realtime input
// thread, so it allocates and locks nothing
nonisolated struct NoiseGate {
    static let defaultThreshold = -48.0

    // kept open this long after the last loud buffer, or the gaps inside a sentence close it
    private static let hold = 0.1
    // opening and closing at once would click
    private static let fade = 0.01

    private var isOpen = true
    private var holdLeft = 0.0
    private var gain: Float = 1

    // threshold in decibels, nil with the gate off
    mutating func process(
        _ input: UnsafePointer<Float>,
        into output: UnsafeMutablePointer<Float>,
        frames: Int,
        sampleRate: Double,
        threshold: Double?
    ) {
        update(level: Self.decibels(of: input, frames: frames), duration: Double(frames) / sampleRate, threshold: threshold)

        let target: Float = isOpen ? 1 : 0
        let step = Float(1 / (Self.fade * sampleRate))

        for index in 0..<frames {
            if gain < target {
                gain = min(target, gain + step)
            } else if gain > target {
                gain = max(target, gain - step)
            }

            output[index] = input[index] * gain
        }
    }

    private mutating func update(level: Double, duration: Double, threshold: Double?) {
        guard let threshold, level < threshold else {
            isOpen = true
            holdLeft = Self.hold
            return
        }

        holdLeft -= duration

        if holdLeft <= 0 {
            isOpen = false
        }
    }

    private static func decibels(of samples: UnsafePointer<Float>, frames: Int) -> Double {
        var sum: Float = 0

        for index in 0..<frames {
            sum += samples[index] * samples[index]
        }

        let rms = (sum / Float(max(frames, 1))).squareRoot()

        return Double(20 * log10(max(rms, 0.000_001)))
    }
}
