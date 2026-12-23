import Foundation
import Observation

// device wide preferences from the settings screens, kept in UserDefaults
@Observable
final class AppSettings {
    enum StreamQuality: String, CaseIterable {
        case standard
        case high

        var maxDimension: Int {
            self == .high ? 1920 : 1280
        }

        // jpeg frames through the extension, 30 per second is what it keeps up with
        var framesPerSecond: Int {
            30
        }
    }

    // the app's own light or dark, or the system's
    enum Appearance: String, CaseIterable {
        case system
        case light
        case dark

        var title: String {
            switch self {
            case .system:
                String(localized: "System")
            case .light:
                String(localized: "Light")
            case .dark:
                String(localized: "Dark")
            }
        }
    }

    enum NoiseSuppression: String {
        case none
        case standard
        // apple's sound isolation, see VoiceIsolation
        case isolation

        // voice isolation until something else is picked. whoever had the switch off stays without
        init(saved: String?, oldSwitch: Bool) {
            self = saved.flatMap(Self.init(rawValue:)) ?? (oldSwitch ? .isolation : .none)
        }
    }

    static let shared = AppSettings()

    private enum Key {
        static let echoCancellation = "settings.echoCancellation"
        // a switch before voice isolation came, still read for whoever had it off
        static let noiseSuppression = "settings.noiseSuppression"
        static let noiseSuppressionMode = "settings.noiseSuppressionMode"
        static let autoGainControl = "settings.autoGainControl"
        static let noiseGate = "settings.noiseGate"
        static let noiseGateThreshold = "settings.noiseGateThreshold"
        static let speakerByDefault = "settings.speakerByDefault"
        static let outputVolume = "settings.outputVolume"
        static let streamQuality = "settings.streamQuality"
        static let appearance = "settings.appearance"
        static let shareAppAudio = "settings.shareAppAudio"
        static let hearYourselfInCalls = "settings.hearYourselfInCalls"
        static let incomingVideoOff = "settings.incomingVideoOff"
        static let soundboardVolume = "settings.soundboardVolume"
        static let doubleTapReaction = "settings.doubleTapReaction"
        static let inputDeviceId = "settings.inputDeviceId"
        static let cameraDeviceId = "settings.cameraDeviceId"
        static let pushToTalk = "settings.pushToTalk"
        static let pushToTalkKey = "settings.pushToTalkKey"
        static let inputGain = "settings.inputGain"
    }

    private let defaults = UserDefaults.standard

    var echoCancellation: Bool {
        didSet { defaults.set(echoCancellation, forKey: Key.echoCancellation) }
    }

    var noiseSuppression: NoiseSuppression {
        didSet { defaults.set(noiseSuppression.rawValue, forKey: Key.noiseSuppressionMode) }
    }

    var autoGainControl: Bool {
        didSet { defaults.set(autoGainControl, forKey: Key.autoGainControl) }
    }

    // sends the mic only while it is louder than the threshold. on ios it needs MixingAudioDevice,
    // like voice isolation
    var noiseGate: Bool {
        didSet { defaults.set(noiseGate, forKey: Key.noiseGate) }
    }

    // in decibels, on the mic meter's scale of -60 to 0
    var noiseGateThreshold: Double {
        didSet { defaults.set(noiseGateThreshold, forKey: Key.noiseGateThreshold) }
    }

    // what the audio device is given, nil with the gate off
    var activeNoiseGateThreshold: Double? {
        noiseGate ? noiseGateThreshold : nil
    }

    var speakerByDefault: Bool {
        didSet { defaults.set(speakerByDefault, forKey: Key.speakerByDefault) }
    }

    // 0 to 2, where 1 plays everyone as they arrive
    var outputVolume: Double {
        didSet { defaults.set(outputVolume, forKey: Key.outputVolume) }
    }

    var streamQuality: StreamQuality {
        didSet { defaults.set(streamQuality.rawValue, forKey: Key.streamQuality) }
    }

    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    // puts the game's sound into a screen share, by swapping webrtc's audio device for
    // MixingAudioDevice. off by default while that is new
    var shareAppAudio: Bool {
        didSet { defaults.set(shareAppAudio, forKey: Key.shareAppAudio) }
    }

    // plays your own mic back to you during a call. like app audio it needs MixingAudioDevice,
    // the built in device has no way to send the mic to the speaker
    var hearYourselfInCalls: Bool {
        didSet { defaults.set(hearYourselfInCalls, forKey: Key.hearYourselfInCalls) }
    }

    // cameras and screen shares are not received at all, to save a weak connection
    var incomingVideoOff: Bool {
        didSet { defaults.set(incomingVideoOff, forKey: Key.incomingVideoOff) }
    }

    // 0 to 1, how loud soundboard sounds play for this person, on top of each sound's own volume
    var soundboardVolume: Double {
        didSet { defaults.set(soundboardVolume, forKey: Key.soundboardVolume) }
    }

    // the shortcode a double tap on a message reacts with, picked from the message menu's
    // edit link like discord's
    var doubleTapReaction: String {
        didSet { defaults.set(doubleTapReaction, forKey: Key.doubleTapReaction) }
    }

    // the mic picked in voice settings, nil for automatic, see AudioInputPreference
    var inputDeviceId: String? {
        didSet { defaults.set(inputDeviceId, forKey: Key.inputDeviceId) }
    }

    // the mac camera picked in voice settings by its unique id, nil for the first one there
    var cameraDeviceId: String? {
        didSet { defaults.set(cameraDeviceId, forKey: Key.cameraDeviceId) }
    }

    // the mic stays closed in a call until a key is held, see PushToTalk
    var pushToTalk: Bool {
        didSet { defaults.set(pushToTalk, forKey: Key.pushToTalk) }
    }

    var pushToTalkKey: PushToTalkKey {
        didSet { defaults.set(pushToTalkKey.rawValue, forKey: Key.pushToTalkKey) }
    }

    // 0 to 1, the input device's own gain where it lets it be set, see AudioInputPreference
    var inputGain: Double {
        didSet { defaults.set(inputGain, forKey: Key.inputGain) }
    }

    private init() {
        defaults.register(defaults: [
            Key.echoCancellation: true,
            Key.noiseSuppression: true,
            Key.autoGainControl: true,
            Key.noiseGateThreshold: NoiseGate.defaultThreshold,
            Key.speakerByDefault: true,
            Key.outputVolume: 1.0,
            Key.soundboardVolume: 1.0,
            Key.doubleTapReaction: "heart",
            Key.inputGain: 1.0
        ])

        echoCancellation = defaults.bool(forKey: Key.echoCancellation)
        noiseSuppression = NoiseSuppression(
            saved: defaults.string(forKey: Key.noiseSuppressionMode),
            oldSwitch: defaults.bool(forKey: Key.noiseSuppression)
        )
        autoGainControl = defaults.bool(forKey: Key.autoGainControl)
        noiseGate = defaults.bool(forKey: Key.noiseGate)
        noiseGateThreshold = defaults.double(forKey: Key.noiseGateThreshold)
        speakerByDefault = defaults.bool(forKey: Key.speakerByDefault)
        outputVolume = defaults.double(forKey: Key.outputVolume)
        shareAppAudio = defaults.bool(forKey: Key.shareAppAudio)
        hearYourselfInCalls = defaults.bool(forKey: Key.hearYourselfInCalls)
        incomingVideoOff = defaults.bool(forKey: Key.incomingVideoOff)
        soundboardVolume = defaults.double(forKey: Key.soundboardVolume)
        doubleTapReaction = defaults.string(forKey: Key.doubleTapReaction) ?? "heart"
        inputDeviceId = defaults.string(forKey: Key.inputDeviceId)
        cameraDeviceId = defaults.string(forKey: Key.cameraDeviceId)
        pushToTalk = defaults.bool(forKey: Key.pushToTalk)
        pushToTalkKey = defaults.string(forKey: Key.pushToTalkKey).flatMap(PushToTalkKey.init(rawValue:)) ?? .rightOption
        inputGain = defaults.double(forKey: Key.inputGain)
        streamQuality = defaults.string(forKey: Key.streamQuality).flatMap(StreamQuality.init(rawValue:)) ?? .standard
        appearance = defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
