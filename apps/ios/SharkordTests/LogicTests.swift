import Foundation
import Testing
@testable import Sharkord

struct ServerAddressTests {
    @Test(arguments: ["chat.example.com", "https://chat.example.com/", "  chat.example.com//  "])
    func typedAddressesBecomeHTTPS(_ typed: String) throws {
        let address = try #require(ServerAddress(userInput: typed))

        #expect(address.baseURL.absoluteString == "https://chat.example.com")
        #expect(!address.isInsecure)
    }

    @Test(arguments: [("192.168.1.5:4991", "http://192.168.1.5:4991"), ("localhost:4991", "http://localhost:4991"), ("8.8.8.8", "https://8.8.8.8"), ("nas.local", "https://nas.local")])
    func aBareLocalAddressUsesPlainHTTP(_ typed: String, _ expected: String) throws {
        let address = try #require(ServerAddress(userInput: typed))

        #expect(address.baseURL.absoluteString == expected)
    }

    @Test(arguments: ["https://chat.example.com/?invite=abc123", "chat.example.com/?invite=abc123", "https://chat.example.com?invite=abc123"])
    func anInviteLinkGivesTheServerAndTheCode(_ typed: String) throws {
        let address = try #require(ServerAddress(userInput: typed))

        #expect(address.baseURL.absoluteString == "https://chat.example.com")
        #expect(ServerAddress.inviteCode(in: typed) == "abc123")
    }

    @Test func aCodeOnItsOwnIsTheCode() {
        #expect(ServerAddress.inviteCode(in: " abc123 ") == "abc123")
        #expect(ServerAddress.inviteCode(in: "chat.example.com") == nil)
        #expect(ServerAddress.inviteCode(in: "") == nil)
    }

    @Test func aSignInCodeGivesTheServerAndTheToken() throws {
        let url = try #require(URL(string: "sharkord://login?server=https%3A%2F%2Fchat.example.com&token=abc.def"))
        let login = try #require(ServerListStore.LinkLogin(url: url))

        #expect(login.server == "https://chat.example.com")
        #expect(login.token == "abc.def")
        #expect(ServerListStore.LinkLogin(url: try #require(URL(string: "sharkord://join?server=x&invite=y"))) == nil)
        #expect(ServerListStore.LinkLogin(url: try #require(URL(string: "https://chat.example.com/?token=abc"))) == nil)
    }

    @Test(arguments: ["ftp://chat.example.com", "https://", ""])
    func nonsenseIsRefused(_ typed: String) {
        #expect(ServerAddress(userInput: typed) == nil)
    }

    @Test(arguments: [
        "http://192.168.1.5:4991", "http://10.0.2.27:4991", "http://172.20.0.4", "http://100.100.1.1",
        "http://localhost:4991", "http://nas.local", "http://box.ts.net", "http://unraid"
    ])
    func plainHTTPIsAllowedOnTheLocalNetworkAndTailscale(_ typed: String) throws {
        let address = try #require(ServerAddress(userInput: typed))

        #expect(!address.isInsecure)
    }

    @Test(arguments: ["http://chat.example.com", "http://8.8.8.8", "http://172.32.0.1", "http://100.128.0.1"])
    func plainHTTPOnTheInternetIsInsecure(_ typed: String) throws {
        let address = try #require(ServerAddress(userInput: typed))

        #expect(address.isInsecure)
    }

    @Test func fileLinksCarryTheirSignedToken() throws {
        let address = try #require(ServerAddress(userInput: "chat.example.com"))
        let file = SharkordFile(
            id: 1, name: "test.pdf", originalName: "test.pdf", size: 10, mimeType: "application/pdf",
            accessToken: "abc", accessTokenExpiresAt: 99
        )

        #expect(address.fileURL(file).absoluteString == "https://chat.example.com/public/test.pdf?accessToken=abc&expires=99")
    }
}

struct SearchTests {
    private func message(content: String?) -> SearchMessage {
        SearchMessage(
            id: 1, channelId: 1, userId: 1, createdAt: 0, channelName: "general", channelIsDm: false,
            plainContent: "", content: content, metadata: nil
        )
    }

    @Test func linksComeOutOfTheHTMLInOrderAndOnce() {
        let links = message(content: """
        <p><a href="https://a.com/x?y=1&amp;z=2">a</a> <a href="https://b.com">b</a> <a href="https://a.com/x?y=1&amp;z=2">again</a> <a href="mailto:x@y.z">mail</a></p>
        """).links

        #expect(links.map(\.absoluteString) == ["https://a.com/x?y=1&z=2", "https://b.com"])
    }

    @Test func aMessageWithoutContentHasNoLinks() {
        #expect(message(content: nil).links.isEmpty)
    }

    @Test func searchInputLeavesOutWhatIsNotSet() throws {
        let data = try JSONEncoder().encode(SearchInput(query: "hello", filters: SearchFilters()))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(json.keys.sorted() == ["query"])
    }

    @Test func dateFiltersCoverWholeDaysInTheLocalTimeZone() throws {
        let calendar = Calendar.current
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 15)))
        var filters = SearchFilters()

        filters.after = day
        filters.before = day

        let input = SearchInput(query: nil, filters: filters)
        let startOfDay = Int(calendar.startOfDay(for: day).timeIntervalSince1970 * 1000)

        #expect(input.before == startOfDay)
        // after takes everything past the end of the picked day
        #expect(input.after == startOfDay + 86_400_000 - 1)
    }

    @Test func pinsOnlyShowInAChannelAndChannelsOnlyForTheServer() {
        #expect(SearchTab.tabs(inChannel: true).contains(.pins))
        #expect(!SearchTab.tabs(inChannel: true).contains(.channels))
        #expect(SearchTab.tabs(inChannel: false).contains(.channels))
        #expect(!SearchTab.tabs(inChannel: false).contains(.pins))
    }

    @Test func activityReadsLikeDiscord() {
        let now = Date.now

        #expect(ChannelActivityText.text(now) == "Active just now")
        #expect(ChannelActivityText.text(now.addingTimeInterval(-58 * 60)) == "Active 58m ago")
        #expect(ChannelActivityText.text(now.addingTimeInterval(-4 * 3600)) == "Active 4h ago")
        #expect(ChannelActivityText.text(now.addingTimeInterval(-3 * 86_400)) == "Active 3d ago")
    }
}

struct TypingTrackerTests {
    private let place = TypingTracker.Place(channelId: 1, parentMessageId: nil)

    @Test func typistsShowInOrderOnceEach() {
        let tracker = TypingTracker()

        tracker.add(2, in: place)
        tracker.add(3, in: place)
        tracker.add(2, in: place)

        #expect(tracker.userIds(in: place) == [2, 3])
    }

    @Test func aThreadIsSeparateFromItsChannel() {
        let tracker = TypingTracker()
        let thread = TypingTracker.Place(channelId: 1, parentMessageId: 9)

        tracker.add(2, in: thread)

        #expect(tracker.userIds(in: place).isEmpty)
        #expect(tracker.userIds(in: thread) == [2])
    }

    @Test func aSentMessageClearsItsAuthor() {
        let tracker = TypingTracker()

        tracker.add(2, in: place)
        tracker.remove(2, from: place)

        #expect(tracker.userIds(in: place).isEmpty)
    }

    @Test func typistsDropOffAfterAPause() async throws {
        let tracker = TypingTracker()

        tracker.add(2, in: place)

        // a busy machine runs the expiry late, so it gets a while
        let deadline = Date.now.addingTimeInterval(10)

        while !tracker.userIds(in: place).isEmpty, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(tracker.userIds(in: place).isEmpty)
    }

    @Test func signalsAreThrottledUntilReset() {
        let tracker = TypingTracker()
        let start = Date.now

        #expect(tracker.shouldSignal(in: place, at: start))
        #expect(!tracker.shouldSignal(in: place, at: start.addingTimeInterval(0.1)))
        #expect(tracker.shouldSignal(in: place, at: start.addingTimeInterval(0.5)))

        tracker.resetSignal(in: place)

        #expect(tracker.shouldSignal(in: place, at: start.addingTimeInterval(0.6)))
    }
}

struct HTMLTextTests {
    @Test func paragraphsAndBreaksBecomeLines() {
        #expect(HTMLText.plainText(from: "<p>one</p><p>two<br>three</p>") == "one\ntwo\nthree")
    }

    @Test func entitiesAreDecoded() {
        #expect(HTMLText.plainText(from: "<p>a &amp; b &lt;c&gt;</p>") == "a & b <c>")
    }

    @Test func bareDomainsBecomeHttpsLinks() {
        #expect(HTMLText.messageHTML(fromMarkdown: "see chat.example.com") == "<p>see <a href=\"https://chat.example.com\">chat.example.com</a></p>")
    }

    @Test func writtenSchemesAreKept() {
        #expect(HTMLText.messageHTML(fromMarkdown: "http://old.example.com") == "<p><a href=\"http://old.example.com\">http://old.example.com</a></p>")
    }

    @Test func textAroundLinksIsEscaped() {
        #expect(HTMLText.messageHTML(fromMarkdown: "<b> https://example.com") == "<p>&lt;b&gt; <a href=\"https://example.com\">https://example.com</a></p>")
    }
}

struct ShortAgeTests {
    private let now = Date(timeIntervalSince1970: 1_000_000_000)

    private func age(secondsAgo: Double) -> String {
        ShortAge.text(since: Int((now.timeIntervalSince1970 - secondsAgo) * 1000), now: now)
    }

    @Test func showsDiscordsShortAges() {
        #expect(age(secondsAgo: 20) == "now")
        #expect(age(secondsAgo: 5 * 60) == "5m")
        #expect(age(secondsAgo: 3 * 3600) == "3h")
        #expect(age(secondsAgo: 15 * 86400) == "15d")
        #expect(age(secondsAgo: 65 * 86400) == "2mo")
        #expect(age(secondsAgo: 400 * 86400) == "1y")
    }
}

struct AvatarInitialsTests {
    // the web's getInitialsFromName, so a person reads the same on both
    @Test(arguments: [("Ada Lovelace", "AL"), ("admin", "A"), ("ross82", "R"), ("Mary Ann Evans", "MA"), ("  padded  name ", "PN")])
    func initialsMatchTheWeb(_ name: String, _ expected: String) {
        #expect(AvatarView.initials(of: name) == expected)
    }
}

@MainActor
struct CameraStartTests {
    private func connection() -> VoiceConnection {
        VoiceConnection(
            audioOptions: VoiceConnection.AudioOptions(
                echoCancellation: true,
                noiseSuppression: true,
                autoGainControl: true,
                speakerByDefault: true,
                outputVolume: 1
            ),
            mixingDevice: nil,
            signal: { _, _ in Data() },
            onFailure: {},
            onVideo: { _, _ in }
        )
    }

    @Test func aCallLeftWhileTheCameraStartsLeavesItOff() async {
        let session = SessionStore(address: nil)
        let left = connection()

        session.voice = left

        // held, so the start cannot finish before the call ends under it
        left.queue.suspend()

        let start = Task { await session.startCamera(on: left, ownUserId: 1) }

        await Task.yield()
        session.stopVoice()
        left.queue.resume()
        await start.value

        #expect(!session.cameraEnabled)
        #expect(session.videoTracks.isEmpty)
        #expect(session.toastMessage == nil)
    }

    @Test func theCameraStaysOffUntilTheCallConnects() async {
        let session = SessionStore(address: nil)
        let connecting = connection()

        session.voice = connecting
        await session.startCamera(on: connecting, ownUserId: 1)

        #expect(!session.cameraEnabled)
        #expect(session.toastMessage != nil)

        session.stopVoice()
    }
}

@MainActor
struct CallActivityTests {
    // ios does not let an app in the background put another one up
    @Test func aDroppedConnectionKeepsTheActivity() {
        let session = SessionStore(address: nil)

        session.callPhase = .awaitingRejoin(1)
        #expect(session.callActivityPhase == .connecting)

        session.callPhase = .leaving(1)
        #expect(session.callActivityPhase == .over)
    }

    @Test func theMicBeingOffOnlyShowsToSomeoneUnmuted() {
        let session = SessionStore(address: nil)

        session.callPhase = .inCall(1)
        session.isMicOff = true

        #expect(status(of: session) == .micOff)

        session.micMuted = true

        #expect(status(of: session) == .muted)
    }

    private func status(of session: SessionStore) -> CallActivityState.Status? {
        guard case .inCall(let call) = session.callActivityPhase else {
            return nil
        }

        return call.status
    }
}

struct HeadsetHoldTests {
    private func wants(_ hold: inout HeadsetHold, previous: String?, current: String?, isNewDevice: Bool = false, isCategoryChange: Bool = false) -> Bool {
        hold.wants("airpods", previous: previous, current: current, isNewDevice: isNewDevice, isCategoryChange: isCategoryChange)
    }

    @Test func aCallMovedOffTheHeadsetStaysOffIt() {
        var hold = HeadsetHold()

        #expect(!wants(&hold, previous: "airpods", current: "phone"))
        // the audio settling on the phone's mic is a route change of its own
        #expect(!wants(&hold, previous: "phone", current: "phone"))
    }

    @Test func aStartingCallTakesTheHeadset() {
        var hold = HeadsetHold()

        #expect(wants(&hold, previous: "phone", current: "phone"))
        #expect(wants(&hold, previous: "airpods", current: "phone", isCategoryChange: true))
    }

    @Test func aHeadsetThatComesBackIsTakenAgain() {
        var hold = HeadsetHold()

        _ = wants(&hold, previous: "airpods", current: "phone")
        #expect(wants(&hold, previous: "phone", current: "phone", isNewDevice: true))

        _ = wants(&hold, previous: "airpods", current: "phone")
        _ = wants(&hold, previous: "phone", current: "airpods")
        #expect(wants(&hold, previous: "phone", current: "phone"))
    }
}

struct VoiceIsolationTests {
    @Test func itIsTheDefaultButNoPickIsLost() {
        #expect(AppSettings.NoiseSuppression(saved: nil, oldSwitch: true) == .isolation)
        #expect(AppSettings.NoiseSuppression(saved: nil, oldSwitch: false) == .none)
        #expect(AppSettings.NoiseSuppression(saved: "standard", oldSwitch: true) == .standard)
        #expect(AppSettings.NoiseSuppression(saved: "none", oldSwitch: true) == .none)
    }

    // the rates of a phone or mac mic and of a bluetooth headset
    @Test(arguments: [48_000.0, 24_000, 16_000]) func aToneThatIsNoVoiceIsTakenOut(sampleRate: Double) throws {
        let isolation = try #require(VoiceIsolation(sampleRate: sampleRate, maxFrames: 8192))
        let tone = (0..<Int(sampleRate) * 3).map { Float(0.1 * sin(2 * .pi * 1000 * Double($0) / sampleRate)) }
        var output = [Float](repeating: 1, count: 480)
        var loudest: Float = 0

        for start in stride(from: 0, to: tone.count - 480, by: 480) {
            #expect(isolation.process(Array(tone[start..<start + 480]), into: &output, frames: 480))

            // it needs a moment to tell what it hears
            if start > tone.count * 2 / 3 {
                loudest = max(loudest, output.map(abs).max() ?? 0)
            }
        }

        #expect(loudest < 0.01)
    }
}

struct NoiseGateTests {
    // 10 ms buffers at 48 khz, as the audio engine hands them over. gives each buffer's last sample
    private func run(_ levels: [Float], threshold: Double?) -> [Float] {
        var gate = NoiseGate()

        return levels.map { level in
            let input = [Float](repeating: level, count: 480)
            var output = [Float](repeating: 0, count: 480)

            gate.process(input, into: &output, frames: 480, sampleRate: 48_000, threshold: threshold)

            return output[479]
        }
    }

    @Test func aQuietMicIsCutOnlyAfterThePauseInASentence() {
        // -20 dB, then -60 dB
        let output = run([0.1] + [Float](repeating: 0.001, count: 20), threshold: -48)

        #expect(output[0] == 0.1)
        #expect(output[5] == 0.001)
        #expect(output[20] == 0)
    }

    @Test func speakingOpensAClosedGateWithinABuffer() {
        let output = run([Float](repeating: 0.001, count: 20) + [0.1], threshold: -48)

        #expect(output[19] == 0)
        #expect(output[20] > 0.09)
    }

    @Test func aGateThatIsOffPassesTheQuietestSound() {
        #expect(run([Float](repeating: 0.001, count: 20), threshold: nil).allSatisfy { $0 == 0.001 })
    }
}

struct HowlGuardTests {
    // readings a tenth of a second apart, each given as how loud it was in decibels, played at
    // the guard's own gain as in a call
    private func gain(after levels: [Double]) -> Double {
        var howlGuard = HowlGuard()
        var energy = 0.0

        for (index, level) in levels.enumerated() {
            energy += pow(10, level / 10) * howlGuard.gain * howlGuard.gain * 0.1
            howlGuard.add(totalEnergy: energy, totalDuration: Double(index + 1) * 0.1, volume: howlGuard.gain)
        }

        return howlGuard.gain
    }

    // as loud as speech got in simulated calls, where it never held that for two seconds
    @Test func speechPlaysAtFullVolume() {
        let sentence = [Double](repeating: -2, count: 15) + [-8, -40]

        #expect(gain(after: sentence + sentence + sentence) == 1)
    }

    @Test func aHowlIsTurnedDownUntilItIsBarelyHeard() {
        #expect(gain(after: [Double](repeating: -1, count: 25)) == 0.5)
        #expect(gain(after: [Double](repeating: -1, count: 90)) == 0.1)
    }

    @Test func theVolumeComesBackOnceItIsQuiet() {
        let howl = [Double](repeating: -1, count: 25)

        #expect(gain(after: howl + [Double](repeating: -50, count: 320)) == 1)
    }
}
