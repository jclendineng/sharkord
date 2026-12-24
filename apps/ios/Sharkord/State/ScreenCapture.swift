import AVFoundation
import os
import WebRTC
#if os(iOS)
import CoreMotion
import UIKit
#endif
#if canImport(ScreenCaptureKit)
import ScreenCaptureKit

// the screen share. the system picker asks what to share, then the app captures it itself and
// hands each frame straight to webrtc, with the game's sound for the mixer when app audio is on
nonisolated final class ScreenCapture: NSObject, @unchecked Sendable {
    typealias AudioHandler = @Sendable (UnsafeBufferPointer<Float>) -> Void

    // MixingAudioDevice.gameSampleRate
    private static let gameFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!

    private let onPicked: @Sendable () -> Void
    private let onStopped: @Sendable () -> Void
    private let onFailed: @Sendable (Error) -> Void
    private let queue = DispatchQueue(label: "com.sharkord.screen-capture")
    #if os(iOS)
    private let motion = CMMotionManager()
    private let motionQueue = OperationQueue()
    #endif
    // SCStream is not marked sendable, but every touch of it is under this lock
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    // the game's audio format can change mid share, the converter follows it. only touched on
    // the queue the stream hands samples to
    private var audioConverter: AVAudioConverter?
    private var audioSourceDescription: AudioStreamBasicDescription?

    private struct State {
        // what the picker last chose, kept here rather than handed across to the main actor
        var filter: SCContentFilter?
        var stream: SCStream?
        var sink: ScreenFrameSink?
        var onAudio: AudioHandler?
        var framesPerSecond = 30.0
        var lastFrameTime: CFTimeInterval = 0
        #if os(iOS)
        // which way the device is held, for frames that don't say which way is up, see rotation(of:)
        var heldOrientation = UIDeviceOrientation.portrait
        var isPad = false
        #endif
    }

    init(
        onPicked: @escaping @Sendable () -> Void,
        onStopped: @escaping @Sendable () -> Void,
        onFailed: @escaping @Sendable (Error) -> Void
    ) {
        self.onPicked = onPicked
        self.onStopped = onStopped
        self.onFailed = onFailed
        super.init()
    }

    // the whole screen, as the broadcast picker shared it, with the system's own mic button
    // left off: the voice channel already carries the mic
    @MainActor
    func presentPicker() {
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()

        #if os(iOS)
        configuration.showsMicrophoneControl = false
        configuration.showsCameraControl = false
        #endif
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true

        // a mac's control centre turns the display only picker down for an ipad app, its own
        // picker of a screen or a window opens
        if Platform.isMac {
            picker.present()
        } else {
            picker.present(using: .display)
        }
    }

    func start(
        sink: ScreenFrameSink,
        maxDimension: Int,
        framesPerSecond: Int,
        onAudio: AudioHandler?
    ) async throws {
        guard let filter = state.withLockUnchecked({ $0.filter }) else {
            return
        }

        let configuration = SCStreamConfiguration()
        let pixelSize = CGSize(
            width: filter.contentRect.width * CGFloat(filter.pointPixelScale),
            height: filter.contentRect.height * CGFloat(filter.pointPixelScale)
        )
        let scale = min(1, CGFloat(maxDimension) / max(pixelSize.width, pixelSize.height, 1))

        var width = Int(pixelSize.width * scale)
        var height = Int(pixelSize.height * scale)

        // an ipad's screen is captured as it lies, landscape however the ipad is held, and a
        // capture sized for portrait drew it on its side, shrunk between black bars. ios can't
        // resize a running capture, nor start a second one on the same pick, so it is sized wide
        // from the start and rotation(of:) turns it upright
        let isPad = await MainActor.run { Platform.isPad }

        if isPad, height > width {
            swap(&width, &height)
        }

        configuration.width = width
        configuration.height = height
        configuration.capturesAudio = onAudio != nil
        configuration.sampleRate = Int(Self.gameFormat.sampleRate)
        configuration.channelCount = 1
        configuration.excludesCurrentProcessAudio = true

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)

        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)

        if onAudio != nil {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }

        state.withLockUnchecked { state in
            state.stream = stream
            state.sink = sink
            state.onAudio = onAudio
            state.framesPerSecond = Double(max(framesPerSecond, 1))
            state.lastFrameTime = 0
            #if os(iOS)
            state.isPad = isPad
            #endif
        }

        #if os(iOS)
        followHeldOrientation()
        #endif

        try await stream.startCapture()

        // stop() can't end a capture that is still starting
        if state.withLockUnchecked({ $0.stream !== stream }) {
            try? await stream.stopCapture()
        }
    }

    #if os(iOS)
    // where the picture sits in the frame, which is all of it unless it was fitted in
    private static func pictureRect(of sampleBuffer: CMSampleBuffer) -> CGRect? {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let value = attachments.first?[.contentRect] as? NSDictionary
        else {
            return nil
        }

        return CGRect(dictionaryRepresentation: value)
    }

    // a share is mostly of other apps, and in the background the app hears nothing of the
    // interface turning, so gravity says which way the device is held, the screen as its holder sees
    // it. flat on a table it says nothing and the last way stands
    private func followHeldOrientation() {
        motion.accelerometerUpdateInterval = 0.25
        motion.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
            guard let self, let gravity = data?.acceleration, max(abs(gravity.x), abs(gravity.y)) > 0.6 else {
                return
            }

            let held: UIDeviceOrientation = if abs(gravity.x) > abs(gravity.y) {
                gravity.x < 0 ? .landscapeLeft : .landscapeRight
            } else {
                gravity.y < 0 ? .portrait : .portraitUpsideDown
            }

            self.state.withLockUnchecked { $0.heldOrientation = held }
        }
    }
    #endif

    func stop() async {
        let stream = state.withLockUnchecked { state in
            let stream = state.stream

            state.stream = nil
            state.sink = nil
            state.onAudio = nil

            return stream
        }

        try? await stream?.stopCapture()

        #if os(iOS)
        motion.stopAccelerometerUpdates()
        #endif

        await MainActor.run {
            SCContentSharingPicker.shared.remove(self)
            SCContentSharingPicker.shared.isActive = false
        }
    }

    private func processVideo(_ sampleBuffer: CMSampleBuffer) {
        guard
            Self.isComplete(sampleBuffer),
            let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else {
            return
        }

        let now = CACurrentMediaTime()
        // the stream has no frame rate of its own on ios, so frames past the setting are dropped
        let sink = state.withLockUnchecked { state -> ScreenFrameSink? in
            guard now - state.lastFrameTime >= 1 / state.framesPerSecond else {
                return nil
            }

            state.lastFrameTime = now

            return state.sink
        }

        sink?.push(pixelBuffer, rotation: rotation(of: sampleBuffer, pixelBuffer))
    }

    private func processAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let handler = state.withLockUnchecked({ $0.onAudio }) else {
            return
        }

        convertAudio(sampleBuffer) { samples in
            handler(samples)
        }
    }

    private func convertAudio(_ sampleBuffer: CMSampleBuffer, into handler: (UnsafeBufferPointer<Float>) -> Void) {
        guard
            let description = CMSampleBufferGetFormatDescription(sampleBuffer),
            let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description)
        else {
            return
        }

        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        var source = streamDescription.pointee

        guard frames > 0 else {
            return
        }

        if audioConverter == nil || !Self.sameFormat(audioSourceDescription, source) {
            guard let format = AVAudioFormat(streamDescription: &source) else {
                return
            }

            audioConverter = AVAudioConverter(from: format, to: Self.gameFormat)
            audioSourceDescription = source
        }

        guard
            let converter = audioConverter,
            let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: frames),
            let output = AVAudioPCMBuffer(
                pcmFormat: Self.gameFormat,
                frameCapacity: AVAudioFrameCount(Double(frames) * Self.gameFormat.sampleRate / source.mSampleRate) + 32
            )
        else {
            return
        }

        input.frameLength = frames

        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frames),
            into: input.mutableAudioBufferList
        ) == noErr else {
            return
        }

        var consumed = false

        converter.convert(to: output, error: nil) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }

            consumed = true
            status.pointee = .haveData

            return input
        }

        guard let channel = output.floatChannelData?[0], output.frameLength > 0 else {
            return
        }

        handler(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    // a frame only says something changed once it is complete, the others carry no image
    private static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let rawStatus = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus)
        else {
            return false
        }

        return status == .complete
    }

    // the frame arrives as the screen lies and says separately which way is up, webrtc turns it
    // on the far side rather than every frame being rotated here. an ipad's frames say nothing
    // and are always the screen's landscape, held upright or not, so they are turned by the
    // interface's orientation instead, which a rotation lock holds as it holds the screen. an
    // iphone's are always its portrait, so an app turned to landscape lies on its side in them
    private func rotation(of sampleBuffer: CMSampleBuffer, _ pixelBuffer: CVPixelBuffer) -> RTCVideoRotation {
        if let tagged = Self.taggedRotation(of: sampleBuffer) {
            return tagged
        }

        #if os(iOS)
        let (isPad, held) = state.withLockUnchecked { ($0.isPad, $0.heldOrientation) }

        // an iphone's own screen never turns upside down, so only its two landscapes count
        if !isPad {
            switch held {
            case .landscapeLeft:
                return ._270
            case .landscapeRight:
                return ._90
            default:
                return ._0
            }
        }

        // the picture rather than the frame, so a screen that was captured upright is left alone
        let frame = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let picture = Self.pictureRect(of: sampleBuffer) ?? frame

        guard picture.width > picture.height else {
            return ._0
        }

        // the device's landscape left is the interface's landscape right
        switch held {
        case .portrait:
            return ._90
        case .portraitUpsideDown:
            return ._270
        case .landscapeRight:
            return ._180
        default:
            return ._0
        }
        #else
        return ._0
        #endif
    }

    private static func taggedRotation(of sampleBuffer: CMSampleBuffer) -> RTCVideoRotation? {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let rawOrientation = attachments.first?[.videoOrientation] as? UInt32,
            let orientation = CGImagePropertyOrientation(rawValue: rawOrientation)
        else {
            return nil
        }

        switch orientation {
        case .right, .rightMirrored:
            return ._90
        case .down, .downMirrored:
            return ._180
        case .left, .leftMirrored:
            return ._270
        default:
            return ._0
        }
    }

    private static func sameFormat(_ previous: AudioStreamBasicDescription?, _ current: AudioStreamBasicDescription) -> Bool {
        guard let previous else {
            return false
        }

        return previous.mSampleRate == current.mSampleRate
            && previous.mChannelsPerFrame == current.mChannelsPerFrame
            && previous.mFormatFlags == current.mFormatFlags
            && previous.mBitsPerChannel == current.mBitsPerChannel
    }
}

nonisolated extension ScreenCapture: SCContentSharingPickerObserver {
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        state.withLockUnchecked { $0.filter = filter }
        onPicked()
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        onFailed(error)
    }
}

nonisolated extension ScreenCapture: SCStreamDelegate, SCStreamOutput {
    // stopped from the system, the control centre's stop button or the screen locking
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStopped()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            processVideo(sampleBuffer)
        case .audio:
            processAudio(sampleBuffer)
        default:
            break
        }
    }
}
#else
// the simulator has no screencapturekit. a stand in so the app still builds there, where a share
// never starts
nonisolated final class ScreenCapture: NSObject, @unchecked Sendable {
    typealias AudioHandler = @Sendable (UnsafeBufferPointer<Float>) -> Void

    init(
        onPicked: @escaping @Sendable () -> Void,
        onStopped: @escaping @Sendable () -> Void,
        onFailed: @escaping @Sendable (Error) -> Void
    ) {
        super.init()
    }

    @MainActor
    func presentPicker() {}

    func start(sink: ScreenFrameSink, maxDimension: Int, framesPerSecond: Int, onAudio: AudioHandler?) async throws {}

    func stop() async {}
}
#endif
