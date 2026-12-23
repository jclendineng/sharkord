#if os(iOS)
import AVFoundation
import CallKit
import os
import WebRTC

// tells ios about the call this device is in. siri asks airpods for their mic the moment it opens,
// while they are still leaving a call ios knows nothing about, and they turn it down. it also puts
// the call on the lock screen, and lets a phone call hold it rather than cut into it.
// a call ios will not take goes on without it, the way every call did before
final class CallReporter: NSObject {
    // what ios can ask of the call, from the lock screen, a headset or siri
    struct Handlers {
        let onEnd: () -> Void
        let onMute: (Bool) -> Void
        // the audio session given to the call, or taken away while a phone call holds it
        let onAudio: (Bool) -> Void
    }

    static let shared = CallReporter()

    private(set) var currentId: UUID?

    private let provider: CXProvider
    private let controller = CXCallController()
    private var handlers: Handlers?
    private var isMuted = false
    private var isHeld = false
    private var isAudioActive = false

    override private init() {
        let configuration = CXProviderConfiguration()

        configuration.supportedHandleTypes = [.generic]
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        // a voice channel is not somebody to call back
        configuration.includesCallsInRecents = false
        provider = CXProvider(configuration: configuration)

        super.init()

        provider.setDelegate(self, queue: nil)
        controller.callObserver.setDelegate(self, queue: nil)
    }

    // returns once ios has given the call the audio session, which it does by itself: audio started
    // before that is stopped again
    func start(name: String, isMuted: Bool, options: VoiceConnection.AudioOptions, handlers: Handlers) async {
        // webrtc's own audio device, which a hold has no other way to reach
        let session = RTCAudioSession.sharedInstance()

        session.useManualAudio = true
        session.isAudioEnabled = true

        // the call before this one can still be playing its leave sound
        if let currentId {
            end(currentId)
        }

        let id = UUID()
        let action = CXStartCallAction(call: id, handle: CXHandle(type: .generic, value: name))

        currentId = id
        self.handlers = handlers
        self.isMuted = false
        isHeld = false
        isAudioActive = false

        // ios activates the session as it is now
        try? AVAudioSession.sharedInstance().setCategory(
            .playAndRecord,
            mode: options.echoCancellation ? .voiceChat : .default,
            options: options.speakerByDefault ? [.allowBluetoothHFP, .defaultToSpeaker] : [.allowBluetoothHFP]
        )

        do {
            try await controller.request(CXTransaction(action: action))
        } catch {
            Log.voice.error("ios did not take the call: \(String(describing: error), privacy: .public)")

            if currentId == id {
                currentId = nil
                self.handlers = nil
            }

            return
        }

        guard currentId == id else {
            return
        }

        let update = CXCallUpdate()

        update.localizedCallerName = name
        update.supportsHolding = true
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        update.hasVideo = false
        provider.reportCall(with: id, updated: update)
        provider.reportOutgoingCall(with: id, connectedAt: nil)
        setMuted(isMuted)

        // the call starts its own audio when ios never says so
        for _ in 0..<40 where currentId == id && !isAudioActive {
            try? await Task.sleep(for: .milliseconds(50))
        }

        if !isAudioActive {
            Log.voice.error("ios did not activate the call's audio")
        }
    }

    func end(_ id: UUID) {
        if currentId == id {
            currentId = nil
            handlers = nil
        }

        request(CXEndCallAction(call: id))
    }

    func setMuted(_ muted: Bool) {
        guard let currentId, muted != isMuted else {
            return
        }

        isMuted = muted
        request(CXSetMutedCallAction(call: currentId, muted: muted))
    }

    private func request(_ action: CXCallAction) {
        controller.request(CXTransaction(action: action)) { error in
            if let error {
                Log.voice.error("ios refused a call action: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func audioChanged(isActive: Bool) {
        Log.voice.notice("ios \(isActive ? "activated" : "deactivated", privacy: .public) the call's audio")
        isAudioActive = isActive

        // one left already has nothing to hold, and the next one's audio is not this one's
        guard currentId != nil else {
            return
        }

        RTCAudioSession.sharedInstance().isAudioEnabled = isActive
        handlers?.onAudio(isActive)
    }
}

// every callback comes on the main queue, see init
extension CallReporter: CXProviderDelegate {
    func providerDidReset(_ provider: CXProvider) {
        let onEnd = handlers?.onEnd

        currentId = nil
        handlers = nil
        onEnd?()
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        // one the app ended itself is no longer the current one
        if action.callUUID == currentId {
            let onEnd = handlers?.onEnd

            currentId = nil
            handlers = nil
            onEnd?()
        }

        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        if action.callUUID == currentId, action.isMuted != isMuted {
            isMuted = action.isMuted
            handlers?.onMute(action.isMuted)
        }

        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        if action.callUUID == currentId {
            isHeld = action.isOnHold
        }

        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        audioChanged(isActive: true)
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        audioChanged(isActive: false)
    }
}

extension CallReporter: CXCallObserverDelegate {
    // a held call stays held when the phone call ends, until somebody finds the button for it
    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        guard let currentId, isHeld, call.hasEnded, call.uuid != currentId else {
            return
        }

        request(CXSetHeldCallAction(call: currentId, onHold: false))
    }
}
#endif
