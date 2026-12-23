import AVFoundation
import Foundation

// the call: joining and leaving, mic, camera, screen share, sounds, reactions and what the
// server says about everyone else in it
extension SessionStore {
    // the quick picks the web shows, QUICK_VOICE_REACTION_EMOJIS
    static let quickVoiceReactions = ["sparkling_heart", "+1", "tada", "clap", "smile", "open_mouth", "cry", "thinking", "-1"]

    func sendVoiceReaction(_ emoji: String) async {
        do {
            try await perform("voice.sendReaction", ["emoji": emoji])
        } catch {
            showError(error)
        }
    }

    // USE_SOUNDBOARD: plays a sound for everyone in this call, this app included through
    // voice.onSound like everyone else's
    func playSound(_ sound: SoundboardSound) async {
        do {
            try await perform("voice.playSound", ["soundId": sound.id])
        } catch {
            showError(error)
        }
    }

    // only here, at the sound's volume and this person's soundboard volume
    func previewSound(_ sound: SoundboardSound, volume: Int? = nil) {
        guard let address else {
            return
        }

        let level = Double(volume ?? sound.volume) / 100 * AppSettings.shared.soundboardVolume

        Task {
            guard let duration = await soundboardPlayer.play(address.fileURL(sound.file), volume: Float(level)) else {
                return
            }

            playingSounds[sound.id, default: 0] += 1
            try? await Task.sleep(for: .seconds(duration))
            playingSounds[sound.id, default: 1] -= 1

            if playingSounds[sound.id] == 0 {
                playingSounds[sound.id] = nil
            }
        }
    }

    func previewLibrarySound(_ key: String) {
        guard let address else {
            return
        }

        previewSound(at: address.url(path: "soundboard-library/\(key).m4a"))
    }

    // a sound not on the server yet, a library one or a freesound result
    func previewSound(at url: URL) {
        Task {
            await soundboardPlayer.play(url, volume: Float(AppSettings.shared.soundboardVolume))
        }
    }

    // at most five at once per person, each gone after a little over two and a half seconds
    func showVoiceReaction(_ emoji: String, from userId: Int) {
        nextVoiceReactionId += 1

        let reaction = VoiceReaction(id: nextVoiceReactionId, emoji: emoji)

        voiceReactions[userId, default: []].append(reaction)
        voiceReactions[userId] = Array(voiceReactions[userId, default: []].suffix(5))

        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2600))
            self?.voiceReactions[userId]?.removeAll { $0.id == reaction.id }
        }
    }

    // MOVE_MEMBERS: puts someone in another voice channel, the web's drag between channels
    func moveToVoice(userId: Int, channelId: Int) async {
        struct MoveInput: Encodable {
            let userId: Int
            let channelId: Int
        }

        do {
            try await perform("voice.moveUser", MoveInput(userId: userId, channelId: channelId))
        } catch {
            showError(error)
        }
    }

    // keyed by the id the server sent: someone whose profile has not arrived has no user yet,
    // and two of them keyed by the user's id were one row to a list
    func voiceParticipants(in channelId: Int) -> [VoiceParticipant] {
        (voiceUsers[channelId] ?? [:])
            .sorted { $0.key < $1.key }
            .map { VoiceParticipant(userId: $0.key, user: usersById[$0.key], state: $0.value) }
    }

    func joinVoice(_ channelId: Int) async {
        #if DEBUG
        // the playground has no server, joining only has to look done for the sheet's motion
        if DebugLaunch.opensVoicePlayground {
            callPhase = .inCall(channelId)
            return
        }
        #endif

        guard let client, !isJoiningVoice, currentVoiceChannelId != channelId else {
            return
        }

        // before the first await, a second tap comes in while the call being left closes
        callPhase = currentVoiceChannelId.map { .switching($0) } ?? .joining

        defer {
            if callPhase == .joining {
                callPhase = .idle
            }
        }

        await onWillJoinVoice?(self)

        if currentVoiceChannelId != nil {
            await leaveVoice(playsSound: false)
        }

        voiceTakenOverChannelId = nil

        // listening still works without the microphone, the user just joins muted
        let canSpeak = await AVAudioApplication.requestRecordPermission()

        if !canSpeak {
            micMuted = true
        }

        do {
            let input = try JSONSerialization.data(withJSONObject: [
                "channelId": channelId,
                "state": ["micMuted": micMuted, "soundMuted": soundMuted]
            ])
            let joined = try await client.rawMutation("voice.join", json: input)
    
            guard
                let object = try JSONSerialization.jsonObject(with: joined) as? [String: Any],
                let capabilities = object["routerRtpCapabilities"]
            else {
                throw VoiceConnection.VoiceError(message: "The server did not answer the voice join.")
            }

            // signed out or dropped while the server answered
            guard callPhase == .joining else {
                return
            }

            callPhase = .signalling(channelId)

            let settings = AppSettings.shared
            let audioOptions = VoiceConnection.AudioOptions(
                echoCancellation: settings.echoCancellation,
                noiseSuppression: settings.noiseSuppression != .none,
                autoGainControl: settings.autoGainControl,
                speakerByDefault: settings.speakerByDefault,
                outputVolume: settings.outputVolume
            )
            #if os(iOS)
            AudioInputPreference.startOver()

            if !Platform.isMac {
                await reportCall(channelId, options: audioOptions)

                // left, from the lock screen too, while ios took it
                guard callPhase == .signalling(channelId) else {
                    return
                }
            }
            #endif

            // a mac always needs it, it is what records the mic picked in voice settings
            let isolatesVoice = settings.noiseSuppression == .isolation
            let needsMixer = Platform.isMac || settings.shareAppAudio || settings.hearYourselfInCalls || settings.noiseGate || isolatesVoice
            let mixer = needsMixer
                ? MixingAudioDevice(options: audioOptions, sharesAppAudio: settings.shareAppAudio, isolatesVoice: isolatesVoice, inputDeviceId: settings.inputDeviceId)
                : nil

            mixer?.isMonitoring = settings.hearYourselfInCalls
            mixer?.noiseGateThreshold = settings.activeNoiseGateThreshold
            mixingDevice = mixer
            isUsingFrontCamera = true

                let connection = VoiceConnection(
                audioOptions: audioOptions,
                mixingDevice: mixer,
                signal: { [weak client] path, json in
                    guard let client else {
                        throw TRPCError(message: "Not connected to the server.", code: nil)
                    }

                    return try await client.rawMutation(path, json: json)
                },
                onFailure: { [weak self] in
                    self?.voiceConnectionFailed()
                },
                onVideo: { [weak self] key, track in
                    self?.videoTracks[key] = track
                    self?.videoTrackChanged(key)
                }
            )

                voice = connection
            #if os(macOS)
            connection.useCamera(settings.cameraDeviceId)
            #endif
            watchSpeaking()

            let routerRtpCapabilities = String(
                decoding: try JSONSerialization.data(withJSONObject: capabilities),
                as: UTF8.self
            )

            try await connection.start(
                routerRtpCapabilities: routerRtpCapabilities,
                // push to talk opens the mic only while its key is held
                micMuted: micMuted || AppSettings.shared.pushToTalk,
                soundMuted: soundMuted,
                canSpeak: canSpeak
            )

            guard callPhase == .signalling(channelId), voice === connection else {
                return
            }

            callPhase = .consuming(channelId)
                playJoinSound(on: connection)
            subscribeToProducers(client)

            // the only voice procedure that is a query, so it cannot go through the signal
            let producers: RemoteProducers = try await client.query("voice.getProducers")
    
            for key in producers.keys where wantsStream(key) {
                await connection.consume(key)
            }

            if callPhase == .consuming(channelId) {
                callPhase = .inCall(channelId)
            }
        } catch {
            // the connection dropped under it, and the call comes back with the connection
            if case .awaitingRejoin = callPhase {
                return
            }

            showError(error)

            if currentVoiceChannelId == channelId {
                await leaveVoice()
            }
        }
    }

    #if os(iOS)
    private func reportCall(_ channelId: Int, options: VoiceConnection.AudioOptions) async {
        let partner = directMessagePartner(for: channelId)

        await CallReporter.shared.start(
            name: partner?.name ?? channel(channelId)?.name ?? "Sharkord",
            isMuted: micMuted,
            options: options,
            handlers: CallReporter.Handlers(
                onEnd: { [weak self] in
                    Task { await self?.leaveVoice() }
                },
                onMute: { [weak self] muted in
                    Task { await self?.followSystemMute(muted) }
                },
                onAudio: { [weak self] isActive in
                    self?.mixingDevice?.setHeld(!isActive)
                }
            )
        )

        // a moderator can have muted it meanwhile
        CallReporter.shared.setMuted(micMuted)
    }

    // a mic that has to stay closed, deafened or muted by a moderator, shows as muted again
    private func followSystemMute(_ muted: Bool) async {
        if muted != micMuted {
            await toggleMicMuted()
        }

        CallReporter.shared.setMuted(micMuted)
    }
    #endif

    // the call's sheet slides off first and the call is left once it has: leaving at the tap
    // emptied the tiles and dropped the video while the sheet was still on its way down
    func leaveVoiceAfterClosing() async {
        guard let channelId = currentVoiceChannelId else {
            return
        }

        // at the tap, while the call's audio still runs: played as it was torn down, the chime
        // was cut off. it is over before the sheet is
        if isInCall {
            callSounds.play(.leave)
        }

        callPhase = .leaving(channelId)

        try? await Task.sleep(for: .milliseconds(400))

        // already over, by joining another call or the connection dropping, and whatever call
        // is current now is not the one this was asked to leave
        guard isLeavingVoice else {
            return
        }

        await leaveVoice()
    }

    // once the call's own audio runs, or after a while for a call that has none, alone with no
    // microphone. a join left before then has no chime
    private func playJoinSound(on connection: VoiceConnection) {
        joinSoundConnection = connection

        let play: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.joinSoundConnection === connection else {
                    return
                }

                self.joinSoundConnection = nil

                #if os(iOS)
                if AppSettings.shared.speakerByDefault {
                    AudioInputPreference.leaveEarpiece()
                }

                await AudioInputPreference.settled()
                #endif

                guard self.voice === connection else {
                    return
                }

                self.callSounds.play(.join)
            }
        }

        connection.whenAudioRuns(play)

        Task {
            try? await Task.sleep(for: .seconds(2))
            play()
        }
    }

    // without the sound for a move to another call, which plays its join sound straight after,
    // and whose audio can't share the hardware with this one while the sound plays out
    func leaveVoice(playsSound: Bool = true) async {
        guard currentVoiceChannelId != nil else {
            return
        }

        stopVoice(playsLeaveSound: playsSound)

        _ = try? await client?.rawMutation("voice.leave", json: nil)

        if renewsFileLinksAfterCall {
            renewsFileLinksAfterCall = false
            renewFileLinks()
        }
    }

    // upstream has no files.sign to renew links with, so FileTokens connects again instead
    func updateFileLinkRenewal() {
        guard let host = address?.baseURL.host() else {
            return
        }

        let signsFiles = serverInfo.map { $0.supports(.fileSigning) } ?? true
        let renew: (() -> Void)? = signsFiles ? nil : { [weak self] in self?.renewFileLinks() }

        FileTokens.shared.setRenewal(renew, for: host)
    }

    // connecting again hands out new links for everything on screen. a call would drop with
    // it, so that waits for the call to end
    private func renewFileLinks() {
        guard phase == .connected else {
            return
        }

        guard currentVoiceChannelId == nil else {
            renewsFileLinksAfterCall = true
            return
        }

        scheduleReconnect()
    }

    func toggleMicMuted() async {
        // deafened, the mic stays closed until you can hear again
        guard !(soundMuted && micMuted) else {
            return
        }

        guard !(isServerMuted && micMuted) else {
            showError(VoiceConnection.VoiceError(message: String(localized: "You were muted by a moderator.")))
            return
        }

        micMuted.toggle()
        callSounds.play(micMuted ? .mute : .unmute)
        voice?.setMicMuted(micMuted || AppSettings.shared.pushToTalk)

        await updateVoiceState(["micMuted": micMuted])
    }

    func toggleCamera() async {
        guard let voice, let ownUserId else {
            return
        }

        if cameraEnabled {
            cameraEnabled = false
            callSounds.play(.cameraOff)
            await voice.stopCamera(ownUserId: ownUserId)
            await updateVoiceState(["webcamEnabled": false])
            return
        }

        guard await AVCaptureDevice.requestAccess(for: .video) else {
            showError(VoiceConnection.VoiceError(message: "Allow camera access in Settings to turn on your camera."))
            return
        }

        await startCamera(on: voice, ownUserId: ownUserId)
    }

    // the permission prompt and the camera starting can outlast the call, whose closing turns the
    // camera off. on for a call that is over, it would show as on in the next one
    func startCamera(on voice: VoiceConnection, ownUserId: Int) async {
        guard self.voice === voice else {
            return
        }

        do {
            let track = try await voice.startCamera()

            guard self.voice === voice else {
                return
            }

            videoTracks[VoiceStreamKey(kind: .video, remoteId: ownUserId)] = track
            cameraEnabled = true
            callSounds.play(.cameraOn)
            await updateVoiceState(["webcamEnabled": true])
        } catch {
            if self.voice === voice {
                showError(error)
            }
        }
    }

    // the share button: the system picker first, sharing starts once something is picked
    func toggleScreenShare() async {
        if isSharingScreen {
            await stopScreenShare()
            return
        }

        guard voice != nil else {
            return
        }

        let capture = screenCapture ?? ScreenCapture(
            onPicked: { [weak self] in
                Task { @MainActor in
                    await self?.startScreenShare()
                }
            },
            onStopped: { [weak self] in
                Task { @MainActor in
                    await self?.stopScreenShare()
                }
            },
            // the system's picker fails on its own side and says nothing on screen
            onFailed: { [weak self] _ in
                Task { @MainActor in
                    self?.showError(VoiceConnection.VoiceError(message: "Could not open the screen share picker."))
                }
            }
        )

        screenCapture = capture
        capture.presentPicker()
    }

    // takes effect on the next share
    func setStreamQuality(_ quality: AppSettings.StreamQuality) {
        AppSettings.shared.streamQuality = quality
    }

    private func startScreenShare() async {
        guard !isSharingScreen, let voice, let screenCapture else {
            return
        }

        let quality = AppSettings.shared.streamQuality
        var onAudio: ScreenCapture.AudioHandler?

        if let mixer = mixingDevice, mixer.sharesAppAudio {
            onAudio = { samples in
                mixer.writeGameAudio(samples)
            }
        }

        do {
            let sink = try await voice.startScreenShare()

            // left while it started, see startCamera
            guard self.voice === voice else {
                return
            }

            try await screenCapture.start(
                sink: sink,
                maxDimension: quality.maxDimension,
                framesPerSecond: quality.framesPerSecond,
                onAudio: onAudio
            )

            guard self.voice === voice else {
                await screenCapture.stop()
                return
            }

            isSharingScreen = true
            callSounds.play(.shareOn)
            await updateVoiceState(["sharingScreen": true])
        } catch {
            await screenCapture.stop()

            guard self.voice === voice else {
                return
            }

            showError(error)
            await voice.stopScreenShare()
        }
    }

    private func stopScreenShare() async {
        await screenCapture?.stop()
        mixingDevice?.clearGameAudio()

        guard isSharingScreen, let voice else {
            return
        }

        isSharingScreen = false
        callSounds.play(.shareOff)
        await voice.stopScreenShare()
        await updateVoiceState(["sharingScreen": false])
    }

    // a mac has no front or back camera, so the button moves on to its next one and keeps it
    func flipCamera() {
        #if os(macOS)
        let settings = AppSettings.shared
        let ids = VoiceConnection.cameras.map(\.uniqueID)
        let index = ids.firstIndex { $0 == settings.cameraDeviceId } ?? 0

        guard ids.count > 1 else {
            return
        }

        settings.cameraDeviceId = ids[(index + 1) % ids.count]
        voice?.useCamera(settings.cameraDeviceId)
        #else
        isUsingFrontCamera.toggle()
        voice?.flipCamera()
        #endif
    }

    #if os(macOS)
    func useCamera(_ uniqueID: String?) {
        voice?.useCamera(uniqueID)
    }

    // a phone filming as the mac's camera goes when it is disconnected or walked off with. the
    // call's camera turns off with it, else everyone is left looking at its last frame
    func cameraDisconnected(_ uniqueID: String) async {
        guard cameraEnabled, let voice, await voice.isFilming(with: uniqueID) else {
            return
        }

        await toggleCamera()
    }
    #endif

    func cameraEffects() async -> VoiceConnection.CameraEffects? {
        await voice?.cameraEffects()
    }

    func performCameraReaction(_ reaction: AVCaptureReactionType) {
        voice?.performReaction(reaction)
    }

    // push to talk's key held or let go. a mic muted by hand stays muted, and only this device's
    // track opens, the server's state is left as it is so the button does not flicker for others
    func setPushToTalkHeld(_ held: Bool) {
        guard AppSettings.shared.pushToTalk, !micMuted else {
            return
        }

        voice?.setMicMuted(!held)
    }

    // push to talk switched on or off in a call closes the mic or opens it to the mute button's
    func applyPushToTalk() {
        voice?.setMicMuted(micMuted || AppSettings.shared.pushToTalk)
    }

    func toggleSoundMuted() async {
        soundMuted.toggle()
        callSounds.play(soundMuted ? .mute : .unmute)
        voice?.setSoundMuted(soundMuted)

        var update = ["soundMuted": soundMuted]

        // deafening closes an open mic, and hearing again opens it back up
        let changesMic = soundMuted ? !micMuted : wasMicOpenBeforeDeafen && !isServerMuted

        wasMicOpenBeforeDeafen = soundMuted && !micMuted

        if changesMic {
            micMuted = soundMuted
            voice?.setMicMuted(micMuted || AppSettings.shared.pushToTalk)
            update["micMuted"] = micMuted
        }

        await updateVoiceState(update)
    }

    func setOutputVolume(_ volume: Double) {
        voice?.setOutputVolume(volume)
    }

    // the server scopes these two to the voice channel the socket is in when it subscribes, so
    // they are taken out after each join; subscribed at connect they would never send anything
    private func subscribeToProducers(_ client: TRPCClient) {
        let newProducerId = client.subscribe("voice.onNewProducer") { [weak self] (event: VoiceProducerEvent) in
            guard
                let self,
                let kind = VoiceStreamKey.Kind(rawValue: event.kind),
                event.channelId == self.currentVoiceChannelId,
                event.remoteId != self.ownUserId
            else {
                return
            }

            let key = VoiceStreamKey(kind: kind, remoteId: event.remoteId)

            guard self.wantsStream(key) else {
                return
            }

            Task { await self.voice?.consume(key) }
        }

        let producerClosedId = client.subscribe("voice.onProducerClosed") { [weak self] (event: VoiceProducerEvent) in
            guard
                let self,
                let kind = VoiceStreamKey.Kind(rawValue: event.kind),
                event.channelId == self.currentVoiceChannelId
            else {
                return
            }

            self.voice?.closeConsumer(VoiceStreamKey(kind: kind, remoteId: event.remoteId))
        }

        producerSubscriptions = (client, [newProducerId, producerClosedId])
    }

    func stopVoice(playsLeaveSound wantsLeaveSound: Bool = true) {
        // here rather than in leaveVoice, so a call ended by another device, a moderator or a
        // dropped connection sounds the same as one left by hand
        let playsLeaveSound = wantsLeaveSound && isInCall

        if playsLeaveSound {
            callSounds.play(.leave)
        }

        joinSoundConnection = nil

        if let screenCapture {
            Task {
                await screenCapture.stop()
            }
        }

        screenCapture = nil
        isSharingScreen = false

        // the ids belong to the client that subscribed, a reconnected one numbers its own from one
        if let producerSubscriptions {
            producerSubscriptions.ids.forEach(producerSubscriptions.client.unsubscribe)
        }

        producerSubscriptions = nil

        #if os(iOS)
        // another server's store stops too when it signs out, with the call not its own
        let reportedId = currentVoiceChannelId == nil ? nil : CallReporter.shared.currentId
        #endif

        // closing the call takes its audio down, which cut the leave sound short, so the call is
        // closed once the sound is over. its state goes now, as it would have
        let close: () -> Void = { [voice] in
            voice?.close()

            #if os(iOS)
            if let reportedId {
                CallReporter.shared.end(reportedId)
            }
            #endif
        }

        if playsLeaveSound {
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                close()
            }
        } else {
            close()
        }

        voice = nil
        speakingTask?.cancel()
        speakingTask = nil
        speakingUserIds = []
        lastSpokeAt = [:]
        mixingDevice = nil

        if case .switching = callPhase {
            callPhase = .joining
        } else {
            callPhase = .idle
        }

        cameraEnabled = false
        videoTracks = [:]
        videoTileHeights = [:]
        requestedLayers = [:]
        connectionQuality = nil
        lastNetworkStats = nil
    }

    // a tile drawing a stream, or nil when it has gone. with simulcast on, the server is asked
    // for the quality the biggest tile needs, so a thumbnail does not pull a full camera
    func setVideoTileHeight(_ pixels: CGFloat?, tile: UUID, for key: VoiceStreamKey) {
        guard key.remoteId != ownUserId else {
            return
        }

        videoTileHeights[key, default: [:]][tile] = pixels

        let tallest = videoTileHeights[key, default: [:]].values.max()

        updateLayer(Self.layer(forPixelHeight: tallest, kind: key.kind), for: key)
    }

    // a new consumer starts at the server's own choice, so the tiles' size is asked for again
    private func videoTrackChanged(_ key: VoiceStreamKey) {
        requestedLayers[key] = nil

        if let tallest = videoTileHeights[key]?.values.max() {
            updateLayer(Self.layer(forPixelHeight: tallest, kind: key.kind), for: key)
        }
    }

    // a quarter of a 1080p camera is 270 lines and a half is 540. a screen share always wants its
    // sharpest while it shows, text gets unreadable sooner than a face does
    private static func layer(forPixelHeight pixels: CGFloat?, kind: VoiceStreamKey.Kind) -> Int {
        guard let pixels else {
            return 0
        }

        if kind == .screen || pixels > 540 {
            return 2
        }

        return pixels > 270 ? 1 : 0
    }

    private func updateLayer(_ layer: Int, for key: VoiceStreamKey) {
        guard settings?.webRtcSimulcastEnabled == true, requestedLayers[key] != layer, let client else {
            return
        }

        requestedLayers[key] = layer

        struct QualityInput: Encodable {
            struct Quality: Encodable {
                let mode: String
                let spatialLayer: Int?
            }

            let remoteId: Int
            let kind: String
            let quality: Quality
        }

        // the top one as auto, which a sender with fewer layers than three still has
        let quality = layer == 2
            ? QualityInput.Quality(mode: "auto", spatialLayer: nil)
            : QualityInput.Quality(mode: "layer", spatialLayer: layer)
        let input = QualityInput(remoteId: key.remoteId, kind: key.kind.rawValue, quality: quality)

        Task {
            do {
                try await client.mutation("voice.setConsumerQuality", input: input)
            } catch {
                // a sender of one layer has none to pick, nothing to tell anyone about
                Log.voice.error("could not set the quality of \(String(describing: key), privacy: .public): \(String(describing: error))")
            }
        }
    }

    // four times a second, as discord's ring reacts. speech sits well above a room's quiet, and
    // a speaker stays lit for a moment after they stop so the ring does not flicker between words
    private func watchSpeaking() {
        speakingTask?.cancel()
        speakingTask = Task { [weak self] in
            var tick = 0

            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: HowlGuard.interval)
                } catch {
                    return
                }

                guard let voice = self?.voice else {
                    return
                }

                // the system changes it without telling the app. a mac call does not go through it
                if tick % 10 == 0, !Platform.isMac {
                    self?.mixingDevice?.systemIsolatesVoice = AVCaptureDevice.activeMicrophoneMode == .voiceIsolation
                }

                let levels = await voice.audioLevels()

                self?.updateSpeaking(own: levels.own, remote: levels.remote)

                tick += 1

                if tick % 20 == 0 {
                    let stats = await voice.networkStats()

                    self?.updateConnectionQuality(stats)
                }
            }
        }
    }

    // the losses since the last reading, so a bad minute long ago does not keep the badge red
    private func updateConnectionQuality(_ stats: VoiceConnection.NetworkStats) {
        let previous = lastNetworkStats
        let lost = stats.packetsLost - (previous?.packetsLost ?? 0)
        let received = stats.packetsReceived - (previous?.packetsReceived ?? 0)
        let total = lost + received

        lastNetworkStats = stats
        connectionQuality = ConnectionQuality(
            ping: stats.roundTrip.map { Int(($0 * 1000).rounded()) },
            loss: total > 0 ? Double(max(lost, 0)) / Double(total) : 0
        )
    }

    private func updateSpeaking(own: Double?, remote: [Int: Double]) {
        let threshold = 0.015
        let now = Date()

        micLevel = micMuted ? 0 : own ?? 0

        for (userId, level) in remote where level > threshold {
            lastSpokeAt[userId] = now
        }

        if let ownUserId, let own, own > threshold, !micMuted {
            lastSpokeAt[ownUserId] = now
        }

        let speaking = Set(lastSpokeAt.filter { now.timeIntervalSince($0.value) < 0.4 }.keys)

        if speaking != speakingUserIds {
            speakingUserIds = speaking
        }
    }

    // whether hearing yourself can be switched on in this call, which needs the mixing device
    var canHearYourselfNow: Bool {
        mixingDevice != nil
    }

    private func wantsStream(_ key: VoiceStreamKey) -> Bool {
        !key.kind.isVideo || !AppSettings.shared.incomingVideoOff
    }

    // turning incoming video off closes each camera and screen share on the server too, so they
    // stop using the connection. turning it back on takes in the ones running now
    func setIncomingVideoOff(_ off: Bool) async {
        guard let voice, let client else {
            return
        }

        if off {
            for key in await voice.consumedVideoKeys() {
                voice.closeConsumer(key)
                try? await perform("voice.closeConsumer", ClosedConsumer(remoteId: key.remoteId, kind: key.kind.rawValue))
            }

            return
        }

        guard let producers: RemoteProducers = try? await client.query("voice.getProducers") else {
            return
        }

        for key in producers.keys where key.kind.isVideo {
            await voice.consume(key)
        }
    }

    func setHearsYourself(_ hears: Bool) {
        mixingDevice?.isMonitoring = hears
    }

    // a call joined without the mixing device takes these two up the next time
    func setVoiceIsolation(_ isolates: Bool) {
        mixingDevice?.setVoiceIsolation(isolates)
    }

    func setNoiseGate(threshold: Double?) {
        mixingDevice?.noiseGateThreshold = threshold
    }

    #if os(macOS)
    func setInputDevice(_ uid: String?) {
        mixingDevice?.setInputDevice(uid)
    }
    #endif

    private func voiceConnectionFailed() {
        guard voice != nil else {
            return
        }

        showError(VoiceConnection.VoiceError(message: "Lost the voice connection."))

        Task {
            await leaveVoice()
        }
    }

    private func updateVoiceState(_ state: [String: Bool]) async {
        guard let client, currentVoiceChannelId != nil else {
            return
        }

        do {
            _ = try await client.rawMutation("voice.updateState", json: try JSONSerialization.data(withJSONObject: state))
        } catch {
            showError(error)
        }
    }

    // the server turns the camera or screen share off when its permission is taken away mid call.
    // only a change from on to off on the server counts, the user's own toggles are already applied
    func followServerMute(_ event: VoiceJoinEvent) {
        guard event.userId == ownUserId else {
            return
        }

        isServerMuted = event.state.serverMuted == true

        if isServerMuted, !micMuted {
            micMuted = true
            voice?.setMicMuted(true)
        }
    }

    func followServerStreamChanges(_ event: VoiceJoinEvent) {
        guard
            event.userId == ownUserId,
            event.channelId == currentVoiceChannelId,
            let previous = voiceUsers[event.channelId]?[event.userId]
        else {
            return
        }

        if previous.webcamEnabled, !event.state.webcamEnabled, cameraEnabled, let voice, let ownUserId {
            cameraEnabled = false

            Task {
                await voice.stopCamera(ownUserId: ownUserId)
            }
        }

        if previous.sharingScreen, !event.state.sharingScreen, isSharingScreen {
            Task {
                await stopScreenShare()
            }
        }
    }

    // someone else in your call joining, leaving, or starting or stopping a share, as the web
    // client sounds them. read before the change is stored, against what was there
    func playSoundForOthers(_ userId: Int, in channelId: Int, state: VoiceUserState?) {
        guard isInCall, userId != ownUserId, channelId == currentVoiceChannelId else {
            return
        }

        let previous = voiceUsers[channelId]?[userId]

        switch (previous, state) {
        case (nil, .some):
            callSounds.play(.otherJoin)
        case (.some, nil):
            callSounds.play(.otherLeave)
        case let (.some(old), .some(new)) where old.sharingScreen != new.sharingScreen:
            callSounds.play(new.sharingScreen ? .otherShareOn : .otherShareOff)
        default:
            break
        }
    }

    func setVoiceUser(_ userId: Int, in channelId: Int, state: VoiceUserState?) {
        var users = voiceUsers[channelId] ?? [:]

        users[userId] = state
        voiceUsers[channelId] = users.isEmpty ? nil : users
    }
}
