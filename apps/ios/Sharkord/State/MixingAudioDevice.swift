import AVFoundation
import os
#if os(iOS)
import UIKit
#endif
import WebRTC

// webrtc's own ios audio device only ever records the microphone. this one stands in for it
// when a screen share should carry the game's sound: it records the mic and plays the call
// through AVAudioEngine like the built in one does, and mixes in the game audio ScreenCapture
// hands over. it also plays the mic back for hearing yourself. on ios it is only used when "share
// app audio", "hear yourself in calls", voice isolation or the noise gate is on, every other call
// keeps webrtc's device. a mac call always uses it, since webrtc's mac device only ever takes the
// system's default mic
nonisolated final class MixingAudioDevice: NSObject, RTCAudioDevice, @unchecked Sendable {
    // what ScreenCapture hands over
    static let gameSampleRate = 48_000.0
    // enough for the largest buffer core audio hands a callback
    private static let maxFrames = 8192
    // game audio further behind than this is dropped rather than played late
    private static let maxGameLatency = 0.2
    // your own voice is played back no later than this, any more and it sounds like an echo
    private static let maxMonitorLatency = 0.08

    private let engine = AVAudioEngine()
    private let options: VoiceConnection.AudioOptions
    // whether the screen share's sound goes into the call, see AppSettings.shareAppAudio
    let sharesAppAudio: Bool
    #if os(macOS)
    // core audio's uid of the mic to record, nil for the system's default
    private var inputDeviceId: String?
    #endif
    private var observers: [NSObjectProtocol] = []
    private var delegate: RTCAudioDeviceDelegate?
    private var sourceNode: AVAudioSourceNode?
    private var sinkNode: AVAudioSinkNode?
    private var inputRate = 48_000.0
    private var outputRate = 48_000.0
    private var gameConverter: AVAudioConverter?
    private let gameAudio = GameAudioRing(capacity: 48_000)
    // the mic on its way to the speaker, written on the input thread and read on the output one
    private let monitorAudio = GameAudioRing(capacity: 48_000)
    private let monitorScratch = UnsafeMutablePointer<Float>.allocate(capacity: MixingAudioDevice.maxFrames)
    // the mic brought to the speaker's rate, which on a headset can be several times the mic's
    private let resampleScratch = UnsafeMutablePointer<Float>.allocate(capacity: MixingAudioDevice.maxFrames * 4)
    // the mic after the noise gate, the engine's own buffer is not ours to write to
    private let micScratch = UnsafeMutablePointer<Float>.allocate(capacity: MixingAudioDevice.maxFrames)
    // only the realtime input thread touches it
    private var noiseGate = NoiseGate()
    private var isolatesVoice: Bool
    // changed only while the engine is stopped, the realtime input thread reads it
    private var voiceIsolation: VoiceIsolation?
    private let recordScratch = UnsafeMutablePointer<Int16>.allocate(capacity: MixingAudioDevice.maxFrames)
    private let playoutScratch = UnsafeMutablePointer<Int16>.allocate(capacity: MixingAudioDevice.maxFrames)
    private let gameScratch = UnsafeMutablePointer<Float>.allocate(capacity: MixingAudioDevice.maxFrames)
    private let flags = OSAllocatedUnfairLock(initialState: Flags())
    private let onStart = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
    #if os(iOS)
    // all three only touched on webrtc's audio thread
    private var isStartingLater = false
    private var showsMicOffNotice = false
    // plays the call without the mic, see listenOnly
    private var listeningEngine: AVAudioEngine?
    // set once, before the call's audio starts
    var onMicOff: (@Sendable (Bool) -> Void)?
    #endif

    private struct Flags {
        var isInitialized = false
        var isPlayoutInitialized = false
        var isRecordingInitialized = false
        var isPlaying = false
        var isRecording = false
        var isMicMuted = false
        var isMonitoring = false
        var noiseGateThreshold: Double?
        var systemIsolatesVoice = false
        var bypassesSystem = false
        var isInterrupted = false
    }

    init(options: VoiceConnection.AudioOptions, sharesAppAudio: Bool, isolatesVoice: Bool, inputDeviceId: String?) {
        self.options = options
        self.sharesAppAudio = sharesAppAudio
        self.isolatesVoice = isolatesVoice
        #if os(macOS)
        self.inputDeviceId = inputDeviceId
        #endif
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)

        micScratch.deallocate()
        recordScratch.deallocate()
        playoutScratch.deallocate()
        gameScratch.deallocate()
        monitorScratch.deallocate()
        resampleScratch.deallocate()
    }

    // with game audio in the same track, muting has to silence only the voice
    var isMicMuted: Bool {
        get { flags.withLock { $0.isMicMuted } }
        set { flags.withLock { $0.isMicMuted = newValue } }
    }

    var isMonitoring: Bool {
        get { flags.withLock { $0.isMonitoring } }
        set {
            flags.withLock { $0.isMonitoring = newValue }

            if !newValue {
                monitorAudio.clear()
            }
        }
    }

    // in decibels, nil with the noise gate off
    var noiseGateThreshold: Double? {
        get { flags.withLock { $0.noiseGateThreshold } }
        set { flags.withLock { $0.noiseGateThreshold = newValue } }
    }

    // ios isolating the voice itself, by the mic mode in control center. run on top of it, with
    // airpods, voice isolation cut into somebody talking on, so only one of them runs: this one on
    // headphones, see updateBypass, and ios's own on the speaker
    var systemIsolatesVoice: Bool {
        get { flags.withLock { $0.systemIsolatesVoice } }
        set { flags.withLock { $0.systemIsolatesVoice = newValue } }
    }

    private static func standsBack(_ flags: Flags) -> Bool {
        flags.systemIsolatesVoice && !flags.bypassesSystem
    }

    // MARK: game audio from the screen share

    // mono float samples at gameSampleRate, from the screen capture's thread
    func writeGameAudio(_ samples: UnsafeBufferPointer<Float>) {
        guard !samples.isEmpty else {
            return
        }

        if inputRate == Self.gameSampleRate {
            gameAudio.write(samples, keepAtMost: Int(inputRate * Self.maxGameLatency))
            return
        }

        guard
            let converter = gameConverter,
            let source = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
            let output = AVAudioPCMBuffer(
                pcmFormat: converter.outputFormat,
                frameCapacity: AVAudioFrameCount(Double(samples.count) * inputRate / Self.gameSampleRate) + 32
            )
        else {
            return
        }

        source.frameLength = AVAudioFrameCount(samples.count)
        source.floatChannelData?[0].update(from: samples.baseAddress!, count: samples.count)

        var consumed = false

        converter.convert(to: output, error: nil) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }

            consumed = true
            status.pointee = .haveData

            return source
        }

        if let channel = output.floatChannelData?[0] {
            gameAudio.write(
                UnsafeBufferPointer(start: channel, count: Int(output.frameLength)),
                keepAtMost: Int(inputRate * Self.maxGameLatency)
            )
        }
    }

    func clearGameAudio() {
        gameAudio.clear()
    }

    #if os(macOS)
    // a mic picked in voice settings during the call, taken on webrtc's audio thread like the
    // engine's other changes
    func setInputDevice(_ uid: String?) {
        delegate?.dispatchAsync { [weak self] in
            guard let self else {
                return
            }

            inputDeviceId = uid
            rebuildEngine()
        }
    }
    #endif

    // switched during the call, on webrtc's audio thread like the engine's other changes
    func setVoiceIsolation(_ isolates: Bool) {
        delegate?.dispatchAsync { [weak self] in
            guard let self, isolatesVoice != isolates else {
                return
            }

            isolatesVoice = isolates
            rebuildEngine()
        }
    }

    // MARK: RTCAudioDevice

    var deviceInputSampleRate: Double { inputRate }
    var inputNumberOfChannels: Int { 1 }
    var deviceOutputSampleRate: Double { outputRate }
    var outputNumberOfChannels: Int { 1 }
    #if os(iOS)
    var inputIOBufferDuration: TimeInterval { AVAudioSession.sharedInstance().ioBufferDuration }
    var inputLatency: TimeInterval { AVAudioSession.sharedInstance().inputLatency + isolationLatency }
    var outputIOBufferDuration: TimeInterval { AVAudioSession.sharedInstance().ioBufferDuration }
    var outputLatency: TimeInterval { AVAudioSession.sharedInstance().outputLatency }
    #else
    // a mac has no session to ask, an engine's buffer there is 512 frames, about 10 ms
    var inputIOBufferDuration: TimeInterval { 0.01 }
    var inputLatency: TimeInterval { engine.inputNode.presentationLatency + isolationLatency }
    var outputIOBufferDuration: TimeInterval { 0.01 }
    var outputLatency: TimeInterval { engine.outputNode.presentationLatency }
    #endif
    // webrtc's echo canceller goes by it to line the mic up with the speaker
    private var isolationLatency: TimeInterval { flags.withLock { Self.standsBack($0) } ? 0 : voiceIsolation?.latency ?? 0 }
    var isInitialized: Bool { flags.withLock { $0.isInitialized } }
    var isPlayoutInitialized: Bool { flags.withLock { $0.isPlayoutInitialized } }
    var isPlaying: Bool { flags.withLock { $0.isPlaying } }
    var isRecordingInitialized: Bool { flags.withLock { $0.isRecordingInitialized } }
    var isRecording: Bool { flags.withLock { $0.isRecording } }

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        self.delegate = delegate

        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()

            try session.setCategory(
                .playAndRecord,
                mode: options.echoCancellation ? .voiceChat : .default,
                options: options.speakerByDefault ? [.allowBluetoothHFP, .defaultToSpeaker] : [.allowBluetoothHFP]
            )
            try session.setPreferredSampleRate(Self.gameSampleRate)
            try session.setPreferredIOBufferDuration(0.01)
            try session.setActive(true)
            Self.preferHeadset(session)
            observeInterruptions()
            observeRoute()
            #endif
            observeConfigurationChanges()
            try setUpEngine()
        } catch {
            Log.voice.error("mixing audio device could not start: \(String(describing: error))")
            return false
        }

        flags.withLock { $0.isInitialized = true }

        delegate.notifyAudioInputParametersChange()
        delegate.notifyAudioOutputParametersChange()

        return true
    }

    func terminateDevice() -> Bool {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []

        stopEngine()
        flags.withLock { $0 = Flags() }
        gameAudio.clear()

        return true
    }

    func initializePlayout() -> Bool {
        flags.withLock { $0.isPlayoutInitialized = true }

        return true
    }

    func startPlayout() -> Bool {
        flags.withLock { $0.isPlaying = true }

        return startEngine()
    }

    func stopPlayout() -> Bool {
        let stillRecording = flags.withLock { flags in
            flags.isPlaying = false

            return flags.isRecording
        }

        if !stillRecording {
            stopEngine()
        }

        return true
    }

    func initializeRecording() -> Bool {
        flags.withLock { $0.isRecordingInitialized = true }

        return true
    }

    func startRecording() -> Bool {
        flags.withLock { $0.isRecording = true }

        return startEngine()
    }

    func stopRecording() -> Bool {
        let stillPlaying = flags.withLock { flags in
            flags.isRecording = false

            return flags.isPlaying
        }

        if !stillPlaying {
            stopEngine()
        }

        return true
    }

    #if os(iOS)
    // airpods or any other headset, when one is there. the session comes up before a bluetooth
    // headset's call link does, and default to speaker then keeps the call on the speaker with
    // the headset in. asking for its mic moves the sound there with it. a pick in the output
    // picker afterwards still wins
    private static func preferHeadset(_ session: AVAudioSession) {
        let headsets: Set<AVAudioSession.Port> = [.bluetoothHFP, .headsetMic, .usbAudio]

        guard let headset = session.availableInputs?.first(where: { headsets.contains($0.portType) }) else {
            return
        }

        // already there, and asking would only hold the call on it
        let input = session.currentRoute.inputs.first

        if input?.uid != headset.uid {
            try? session.setPreferredInput(headset)
        }
    }

    // ios's processing, its voice isolation with it, cannot be turned down by the app, only passed
    // by. on headphones there is no speaker for it to cancel, so there voice isolation can do
    // without it. off them it has to come back at once, or the call hears itself
    private func updateBypass() {
        let headphones: Set<AVAudioSession.Port> = [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio]
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let isOnHeadphones = !outputs.isEmpty && outputs.allSatisfy { headphones.contains($0.portType) }
        let input = engine.inputNode
        let bypasses = isOnHeadphones && voiceIsolation != nil && input.isVoiceProcessingEnabled

        if input.isVoiceProcessingEnabled, input.isVoiceProcessingBypassed != bypasses {
            input.isVoiceProcessingBypassed = bypasses
        }

        flags.withLock { $0.bypassesSystem = bypasses }
    }

    private func observeRoute() {
        let observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.delegate?.dispatchAsync {
                self?.updateBypass()
            }
        }

        observers.append(observer)
    }

    // a phone call or siri stops the engine and nothing starts it again by itself. until it is over
    // the engine has to stay stopped: starting it takes the sound back, which closed siri at once
    private func observeInterruptions() {
        let observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let isOver = type == AVAudioSession.InterruptionType.ended.rawValue

            Log.voice.notice("call audio interruption \(isOver ? "ended" : "began", privacy: .public)")

            // here rather than on webrtc's thread, where the engine stopping may be dealt with first
            self?.flags.withLock { $0.isInterrupted = !isOver }

            guard isOver else {
                return
            }

            // the engine first, which takes the session back itself. asking for the session waits half a
            // second for airpods, and the engine starting after that drops their link and waits for
            // it again. siri opened before the mic runs again costs the call its mic, see listenOnly
            self?.delegate?.dispatchAsync {
                guard let self else {
                    return
                }

                if !self.startEngine() {
                    try? AVAudioSession.sharedInstance().setActive(true)
                }

                // a phone call taken on airpods can leave another mic behind, with another rate
                self.followConfigurationChange()
            }
        }

        // ios does not promise to say when an interruption ends, and can refuse the engine right
        // after one. the session cannot be taken back while a phone call goes on, so that one keeps
        // the call waiting
        let returnObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.delegate?.dispatchAsync {
                guard let self, self.isStoppedInCall else {
                    return
                }

                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                } catch {
                    return
                }

                self.flags.withLock { $0.isInterrupted = false }
                self.followConfigurationChange()
            }
        }

        observers += [observer, returnObserver]
    }
    #endif

    // a mic plugged in or out, or the default one changing, stops the engine, and the new device
    // can have another rate. it is built again for it on webrtc's audio thread, which is where
    // the rates it was told about have to change
    private func observeConfigurationChanges() {
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let changed = (notification.object as? AVAudioEngine).map(ObjectIdentifier.init)

            self?.delegate?.dispatchAsync {
                guard let self else {
                    return
                }

                if changed == ObjectIdentifier(self.engine) {
                    self.followConfigurationChange()
                }

                #if os(iOS)
                if let listeningEngine = self.listeningEngine, changed == ObjectIdentifier(listeningEngine) {
                    self.startLater()
                }
                #endif
            }
        }

        observers.append(observer)
    }

    // ios stops the engine for changes that keep the rates too, voice processing settling among
    // them, and starting it again is enough there. building it again each time would set off the
    // next change
    private func followConfigurationChange() {
        #if os(iOS)
        let (isWanted, isInterrupted) = flags.withLock { ($0.isPlaying || $0.isRecording, $0.isInterrupted) }

        // looked at again once it is over
        if isInterrupted {
            return
        }

        let keepsRates = engine.inputNode.outputFormat(forBus: 0).sampleRate == inputRate
            && engine.outputNode.inputFormat(forBus: 0).sampleRate == outputRate

        if keepsRates, !isWanted || startEngine() {
            return
        }
        #endif

        rebuildEngine()
    }

    private func rebuildEngine() {
        engine.stop()

        if let sinkNode {
            engine.detach(sinkNode)
        }

        if let sourceNode {
            engine.detach(sourceNode)
        }

        sinkNode = nil
        sourceNode = nil
        gameConverter = nil

        do {
            try setUpEngine()
        } catch {
            Log.voice.error("mixing audio device could not follow the new mic: \(String(describing: error))")
            return
        }

        delegate?.notifyAudioInputParametersChange()
        delegate?.notifyAudioOutputParametersChange()

        let isRunning = flags.withLock { $0.isPlaying || $0.isRecording }

        if isRunning, !startEngine() {
            #if os(iOS)
            startLater()
            #endif
        }
    }

    #if os(iOS)
    private var isStoppedInCall: Bool {
        !engine.isRunning && flags.withLock { $0.isPlaying || $0.isRecording }
    }

    // siri opened again while the call's sound was still coming back makes ios refuse the engine
    private func startLater() {
        guard !isStartingLater else {
            return
        }

        isStartingLater = true

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.startAgain(isInBackground: UIApplication.shared.applicationState == .background)
        }
    }

    // on its own because a closure written in the task above belongs to the main thread, and swift
    // ends the app when webrtc's audio thread runs it
    private func startAgain(isInBackground: Bool) {
        delegate?.dispatchAsync { [weak self] in
            guard let self else {
                return
            }

            isStartingLater = false

            guard isStoppedInCall else {
                return
            }

            if isInBackground {
                listenOnly()
            } else {
                followConfigurationChange()
            }
        }
    }

    // in the background ios only gives the mic back to an app that was recording when it was
    // interrupted. once that is lost it refuses until the app is opened, however often it is
    // asked, so until then the call is only played. with no sound at all ios would freeze the app
    // and the call would drop
    private func listenOnly() {
        guard listeningEngine?.isRunning != true, !flags.withLock({ $0.isInterrupted }) else {
            return
        }

        let listening = AVAudioEngine()

        do {
            _ = try attachPlayout(to: listening)
            try listening.start()
            listeningEngine = listening
            Log.voice.notice("no mic until the app is opened, playing the call without it")
            showMicOffNotice()
        } catch {
            listeningEngine = nil
            Log.voice.error("could not play the call without the mic: \(String(describing: error), privacy: .public)")
            startLater()
        }
    }

    // once until the mic is back, siri opened again starts the listening over. someone muted is
    // not expecting to be heard
    private func showMicOffNotice() {
        guard !showsMicOffNotice, flags.withLock({ $0.isRecording && !$0.isMicMuted }) else {
            return
        }

        showsMicOffNotice = true
        MicOffNotice.show()
        onMicOff?(true)
    }

    private func clearMicOffNotice() {
        guard showsMicOffNotice else {
            return
        }

        showsMicOffNotice = false
        MicOffNotice.clear()
        onMicOff?(false)
    }
    #endif

    // MARK: engine

    private func setUpEngine() throws {
        let input = engine.inputNode

        // the system's echo cancellation, which the built in device gets from its voice
        // processing unit. it has to be on before the formats are read. a mac keeps webrtc's own
        // echo canceller, as its built in device did: voice processing there turns down every
        // other app's sound, a game's among them, and records only the default mic
        #if os(iOS)
        if options.echoCancellation, !input.isVoiceProcessingEnabled {
            try input.setVoiceProcessingEnabled(true)
        }
        #else
        AudioInputPreference.apply(to: engine, inputDeviceId: inputDeviceId)
        #endif

        let inputFormat = input.outputFormat(forBus: 0)
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)

        inputRate = inputFormat.sampleRate
        outputRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : inputRate

        if
            inputRate != Self.gameSampleRate,
            let from = AVAudioFormat(standardFormatWithSampleRate: Self.gameSampleRate, channels: 1),
            let to = AVAudioFormat(standardFormatWithSampleRate: inputRate, channels: 1)
        {
            gameConverter = AVAudioConverter(from: from, to: to)
        }

        voiceIsolation = isolatesVoice ? VoiceIsolation(sampleRate: inputRate, maxFrames: Self.maxFrames) : nil

        let sink = AVAudioSinkNode { [unowned self] timestamp, frameCount, bufferList in
            self.deliverRecorded(timestamp: timestamp, frameCount: frameCount, bufferList: bufferList)
        }

        engine.attach(sink)
        try engine.connectNode(input, to: sink, format: inputFormat)

        sourceNode = try attachPlayout(to: engine)
        sinkNode = sink
        #if os(iOS)
        updateBypass()
        #endif
        engine.prepare()
    }

    private func attachPlayout(to engine: AVAudioEngine) throws -> AVAudioSourceNode {
        guard let playoutFormat = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 1) else {
            throw VoiceConnection.VoiceError(message: "Could not set up call audio.")
        }

        let source = AVAudioSourceNode(format: playoutFormat) { [unowned self] _, timestamp, frameCount, bufferList in
            self.renderPlayout(timestamp: timestamp, frameCount: frameCount, bufferList: bufferList)
        }

        engine.attach(source)
        try engine.connectNode(source, to: engine.mainMixerNode, format: playoutFormat)

        return source
    }

    private func stopEngine() {
        #if os(iOS)
        listeningEngine?.stop()
        listeningEngine = nil
        clearMicOffNotice()
        #endif
        engine.stop()
    }

    // the engine running, for the join chime to wait for: a sound started before it was cut off
    // as the engine took the audio over
    func whenRunning(_ action: @escaping @Sendable () -> Void) {
        let runsNow = onStart.withLock { pending in
            if engine.isRunning {
                return true
            }

            pending = action
            return false
        }

        if runsNow {
            action()
        }
    }

    private func startEngine() -> Bool {
        // an interrupted one starts once that is over
        guard !engine.isRunning, !flags.withLock({ $0.isInterrupted }) else {
            return true
        }

        #if os(iOS)
        // both would ask webrtc for the call's sound at once
        listeningEngine?.stop()
        listeningEngine = nil
        #endif

        do {
            try engine.start()
            #if os(iOS)
            clearMicOffNotice()
            #endif

            let action = onStart.withLock { pending in
                defer {
                    pending = nil
                }

                return pending
            }

            action?()
            return true
        } catch {
            Log.voice.error("mixing audio engine failed to start: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // the realtime input thread: mic, muted or not, plus whatever game audio is waiting
    private func deliverRecorded(
        timestamp: UnsafePointer<AudioTimeStamp>,
        frameCount: AVAudioFrameCount,
        bufferList: UnsafePointer<AudioBufferList>
    ) -> OSStatus {
        let state = flags.withLock { $0 }
        let frames = min(Int(frameCount), Self.maxFrames)

        guard state.isRecording, let delegate, frames > 0 else {
            return noErr
        }

        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        var mic: UnsafeMutablePointer<Float>?

        if let recorded = buffers.first?.mData?.assumingMemoryBound(to: Float.self) {
            let isIsolated = !Self.standsBack(state) && voiceIsolation?.process(recorded, into: micScratch, frames: frames) == true

            // before the game audio is mixed in, which neither may cut
            noiseGate.process(isIsolated ? micScratch : recorded, into: micScratch, frames: frames, sampleRate: inputRate, threshold: state.noiseGateThreshold)
            mic = micScratch
        }

        let gameFrames = gameAudio.read(into: gameScratch, count: frames)

        if state.isMonitoring, !state.isMicMuted, let mic {
            let count = resample(mic, frames: frames)

            monitorAudio.write(
                UnsafeBufferPointer(start: resampleScratch, count: count),
                keepAtMost: Int(outputRate * Self.maxMonitorLatency)
            )
        }

        for index in 0..<frames {
            let voice = state.isMicMuted || mic == nil ? 0 : mic![index]
            let game = index < gameFrames ? gameScratch[index] : 0
            let mixed = max(-1, min(1, voice + game))

            recordScratch[index] = Int16(mixed * Float(Int16.max))
        }

        var recorded = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: UInt32(frames * MemoryLayout<Int16>.size),
                mData: recordScratch
            )
        )
        var actionFlags = AudioUnitRenderActionFlags()

        return delegate.deliverRecordedData(&actionFlags, timestamp, 1, UInt32(frames), &recorded, nil, nil)
    }

    // the mic at the speaker's rate, by straight lines between samples: a headset can record at
    // a lower rate than it plays, and played as it came the voice would be pitched. nothing is
    // allocated, this runs on the realtime input thread
    private func resample(_ mic: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        let ratio = outputRate / inputRate
        let count = min(Int(Double(frames) * ratio), Self.maxFrames * 4)

        for index in 0..<count {
            let position = Double(index) / ratio
            let lower = min(Int(position), frames - 1)
            let upper = min(lower + 1, frames - 1)
            let fraction = Float(position - Double(lower))

            resampleScratch[index] = mic[lower] + (mic[upper] - mic[lower]) * fraction
        }

        return count
    }

    // the realtime output thread: webrtc mixes everyone in the call into 16 bit samples
    private func renderPlayout(
        timestamp: UnsafePointer<AudioTimeStamp>,
        frameCount: AVAudioFrameCount,
        bufferList: UnsafeMutablePointer<AudioBufferList>
    ) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let frames = min(Int(frameCount), Self.maxFrames)

        guard let output = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else {
            return noErr
        }

        let state = flags.withLock { $0 }
        let monitoredFrames = state.isMonitoring ? monitorAudio.read(into: monitorScratch, count: frames) : 0
        var callStatus: OSStatus = -1

        // webrtc only starts playing once someone else's audio arrives, so alone in a channel
        // there is no call to mix your own voice into, and it plays by itself
        if state.isPlaying, let delegate {
            var playout = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(frames * MemoryLayout<Int16>.size),
                    mData: playoutScratch
                )
            )
            var actionFlags = AudioUnitRenderActionFlags()

            callStatus = delegate.getPlayoutData(&actionFlags, timestamp, 0, UInt32(frames), &playout)
        }

        for index in 0..<frames {
            let call = callStatus == noErr ? Float(playoutScratch[index]) / Float(Int16.max) : 0
            let own = index < monitoredFrames ? monitorScratch[index] : 0

            output[index] = max(-1, min(1, call + own))
        }

        if Int(frameCount) > frames {
            (output + frames).update(repeating: 0, count: Int(frameCount) - frames)
        }

        return noErr
    }
}

// single producer, single consumer: the receiver writes, the realtime input thread reads
nonisolated final class GameAudioRing: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let state = OSAllocatedUnfairLock(initialState: (start: 0, count: 0))

    init(capacity: Int) {
        self.capacity = capacity
        self.storage = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    }

    deinit {
        storage.deallocate()
    }

    // anything beyond keepAtMost is the oldest audio, and is dropped to stay close to live
    func write(_ samples: UnsafeBufferPointer<Float>, keepAtMost: Int) {
        let limit = min(keepAtMost, capacity)

        // the samples are only read inside the lock, the unchecked form lets the pointer in
        state.withLockUnchecked { state in
            for sample in samples.suffix(limit) {
                let end = (state.start + state.count) % capacity

                storage[end] = sample

                if state.count < limit {
                    state.count += 1
                } else {
                    state.start = (state.start + 1) % capacity
                }
            }
        }
    }

    func read(into destination: UnsafeMutablePointer<Float>, count: Int) -> Int {
        state.withLockUnchecked { state in
            let available = min(count, state.count)

            for index in 0..<available {
                destination[index] = storage[(state.start + index) % capacity]
            }

            state.start = (state.start + available) % capacity
            state.count -= available

            return available
        }
    }

    func clear() {
        state.withLock { $0 = (0, 0) }
    }
}
