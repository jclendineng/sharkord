import AudioToolbox
import AVFoundation

// apple's sound isolation run on the mic by the app itself: a baby crying or a fan goes, the voice
// stays. the system's own Voice Isolation can only be turned on by the user, in control center,
// and not at all for a mac call, which records without the system's voice processing
nonisolated final class VoiceIsolation {
    // out of complete silence the unit cuts the first 100 ms of a word, which it does not after the
    // faintest noise. this one, about -75 dB, it takes out itself
    private struct Hiss {
        private var state: UInt32 = 1

        // no system random numbers, this runs on the realtime input thread
        mutating func next() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223

            return (Float(state) / Float(UInt32.max) * 2 - 1) * 0.0003
        }
    }

    // in seconds, what the unit holds the mic back by
    let latency: Double

    private let unit: AUAudioUnit
    private let render: AURenderBlock
    private let scratch: UnsafeMutablePointer<Float>
    private var time = AudioTimeStamp()
    private var hiss = Hiss()

    private static let description = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_AUSoundIsolation,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    )

    // for an engine that is not webrtc's, the mic test's
    static func effect() -> AVAudioUnitEffect {
        let effect = AVAudioUnitEffect(audioComponentDescription: description)

        setUp(effect.auAudioUnit)

        return effect
    }

    // nil where the unit does not take the mic's rate, the mic is then sent as it is
    init?(sampleRate: Double, maxFrames: Int) {
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
            let unit = try? AUAudioUnit(componentDescription: Self.description)
        else {
            return nil
        }

        do {
            try unit.inputBusses[0].setFormat(format)
            try unit.outputBusses[0].setFormat(format)
            unit.inputBusses[0].isEnabled = true
            unit.maximumFramesToRender = AUAudioFrameCount(maxFrames)
            Self.setUp(unit)
            try unit.allocateRenderResources()
        } catch {
            Log.voice.error("voice isolation could not start: \(String(describing: error))")
            return nil
        }

        self.unit = unit
        render = unit.renderBlock
        latency = unit.latency
        scratch = .allocate(capacity: maxFrames)
        time.mFlags = .sampleTimeValid

        // a second of it ahead of the call, or the call's first word would be cut
        let silence = [Float](repeating: 0, count: 480)
        var output = silence

        for _ in 0..<Int(sampleRate) / silence.count {
            _ = process(silence, into: &output, frames: silence.count)
        }
    }

    deinit {
        scratch.deallocate()
    }

    // the hiss for effect(), mixed into the mic ahead of it
    static func hissNode(format: AVAudioFormat) -> AVAudioSourceNode {
        var hiss = Hiss()

        return AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
                let samples = buffer.mData?.assumingMemoryBound(to: Float.self)

                for index in 0..<Int(frameCount) {
                    samples?[index] = hiss.next()
                }
            }

            return noErr
        }
    }

    private static func setUp(_ unit: AUAudioUnit) {
        let parameters = unit.parameterTree

        parameters?.parameter(withAddress: AUParameterAddress(kAUSoundIsolationParam_WetDryMixPercent))?.value = 100
        // the other kind, high quality voice, let a cry through while nobody talked
        parameters?.parameter(withAddress: AUParameterAddress(kAUSoundIsolationParam_SoundToIsolate))?.value =
            AUValue(kAUSoundIsolationSoundType_Voice)
    }

    // on the realtime input thread
    func process(_ input: UnsafePointer<Float>, into output: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
        for index in 0..<frames {
            scratch[index] = input[index] + hiss.next()
        }

        let input = scratch
        let size = UInt32(frames * MemoryLayout<Float>.size)
        var flags = AudioUnitRenderActionFlags()
        var buffers = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: output)
        )

        let status = render(&flags, &time, AUAudioFrameCount(frames), 0, &buffers) { _, _, _, _, wanted in
            let buffer = UnsafeMutableAudioBufferListPointer(wanted)[0]

            if let data = buffer.mData {
                memcpy(data, input, Int(size))
            } else {
                wanted.pointee.mBuffers.mData = UnsafeMutableRawPointer(input)
            }

            return noErr
        }

        time.mSampleTime += Double(frames)

        return status == noErr
    }
}
