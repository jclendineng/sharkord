import AuthenticationServices
import AVFoundation
import Foundation
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UserNotifications

@Observable
final class SessionStore {
    enum Phase: Hashable {
        case signedOut
        case connecting
        case needsServerPassword(handshakeHash: String)
        case connected
        case reconnecting(attempt: Int)

        var isReconnecting: Bool {
            if case .reconnecting = self {
                return true
            }

            return false
        }

        var needsServerPassword: Bool {
            if case .needsServerPassword = self {
                return true
            }

            return false
        }
    }

    enum CallPhase: Equatable {
        case idle
        // leaving one call on the way into another
        case switching(Int)
        case joining
        case signalling(Int)
        case consuming(Int)
        case inCall(Int)
        // behind a closing sheet
        case leaving(Int)
        // the server drops a socket's voice session with the socket, so a reconnect rejoins it
        case awaitingRejoin(Int)
    }

    struct ChannelSection: Identifiable {
        let id: Int
        let title: String?
        let channels: [Channel]
    }

    var phase: Phase
    // a reconnect usually finishes before anyone notices, the banner waits a moment first
    var showsReconnectingBanner = false
    var errorMessage: String?
    // set when the server refused the sign in rather than you logging out, so the login screen opens once
    var wantsSignInPrompt = false
    private(set) var toastMessage: String?
    // someone a menu asked to block, asked about over the whole window once the menu has gone
    var userAwaitingBlock: PublicUser?
    // a kick or ban a member menu asked for, confirmed the same way
    var moderationAwaiting: PendingModeration?

    @ObservationIgnored private var toastTask: Task<Void, Never>?

    var address: ServerAddress?
    var serverName = ""
    var serverVersion: String?
    var serverId: String?
    var serverInfo: ServerInfo? {
        didSet {
            updateFileLinkRenewal()
        }
    }
    // links that ran out during a call, renewed once it ends
    var renewsFileLinksAfterCall = false

    func supports(_ feature: ServerFeature) -> Bool {
        serverInfo?.supports(feature) == true
    }

    // the address the server's admins set for reports, nil while they haven't
    var reportEmail: String? {
        guard let email = serverInfo?.reportEmail, !email.isEmpty else {
            return nil
        }

        return email
    }
    // highlighted in the channel list and opened when the server is picked in the rail
    var lastChannelId: Int?
    // the chat last put on screen, a direct message too, so a rotation keeps it open
    var shownChannelId: Int?
    var notificationLevels: [Int: ChannelNotificationLevel] = [:]
    // when a mute for a while ends, by channel, in milliseconds
    var mutedUntil: [Int: Int] = [:]
    var pinnedChannelIds: [Int] = []
    var hidesMutedChannels = false
    // voice channels showing who is in them as faces alone, on this device
    var namesHiddenChannelIds: [Int] = []
    var allowsDirectMessages = true
    var friendLists = FriendLists()
    var deviceBlockedUserIds: [Int] = []
    // what this account picked, which the member list cannot say for invisible
    var ownPresence = Presence.online
    var ownCustomStatus: String?
    var ownUserId: Int?
    var ownUserHasPassword = true
    // set when a password sign in was right but two-factor is on, so the code field shows
    var needsTwoFactorCode = false
    // a new account's recovery code from upstream's server, until it has been seen
    var recoveryCode: String?
    // TOTP_REQUIRED_MESSAGE in packages/shared
    static let twoFactorRequiredMessage = "Enter the code from your authenticator app."
    var categories: [ChannelCategory] = []
    var channels: [Channel] = []
    var usersById: [Int: PublicUser] = [:]
    var unreadCounts: [Int: Int] = [:]
    var rolesById: [Int: Role] = [:]
    var customEmojis: [CustomEmoji] = []
    var stickers: [Sticker] = []
    var sounds: [SoundboardSound] = []
    // how many times each sound is playing here right now, its tile lights up while it does
    var playingSounds: [Int: Int] = [:]
    var settings: PublicSettings?
    // keyed by channel id, only private channels are bound by it, as on the web
    private(set) var channelPermissions: [Int: [String: Bool]] = [:]
    var directMessages: [DirectMessageConversation] = []
    // a server from upstream 0.0.29 on, and this fork's since matching it, sends them with the
    // join and updates them one by one. upstream has no dms.get
    var directMessagesComeWithJoin = false
    // the closed ones the join sent, kept so a message in one brings it back with whoever it is with
    var closedDirectMessages: [Int: DirectMessageConversation] = [:]
    var client: TRPCClient?
    let typing = TypingTracker()
    var token: String?
    // set when a notification is tapped, the tab owning that channel opens it and clears it
    var requestedChannelId: Int?
    // who is in which voice channel, keyed by channel id then user id
    var voiceUsers: [Int: [Int: VoiceUserState]] = [:]
    var callPhase = CallPhase.idle

    var currentVoiceChannelId: Int? {
        switch callPhase {
        case .idle, .joining, .awaitingRejoin:
            return nil
        case .switching(let channelId), .signalling(let channelId), .consuming(let channelId), .inCall(let channelId), .leaving(let channelId):
            return channelId
        }
    }

    var isJoiningVoice: Bool {
        switch callPhase {
        case .switching, .joining, .signalling, .consuming:
            return true
        case .idle, .inCall, .leaving, .awaitingRejoin:
            return false
        }
    }

    // the call is on its way out behind a closing sheet, nothing should come up for it meanwhile
    var isLeavingVoice: Bool {
        if case .leaving = callPhase {
            return true
        }

        return false
    }

    // the leave sound only follows a call that was really joined, not a join that failed
    var isInCall: Bool {
        switch callPhase {
        case .consuming, .inCall:
            return true
        default:
            return false
        }
    }
    // the emoji each person in the call just sent, VOICE_REACTION_DURATION_MS on the web
    var voiceReactions: [Int: [VoiceReaction]] = [:]
    @ObservationIgnored var nextVoiceReactionId = 0
    // who in this device's call is talking, for discord's green ring
    var speakingUserIds: Set<Int> = []
    // your own in the call, from 0 to 1, nothing while muted
    var micLevel = 0.0
    var lastSpokeAt: [Int: Date] = [:]
    var speakingTask: Task<Void, Never>?
    // the channel this device was in until the account joined voice from another one, for
    // discord's banner offering to take it back
    var voiceTakenOverChannelId: Int?
    var micMuted = false {
        didSet {
            #if os(iOS)
            if currentVoiceChannelId != nil {
                CallReporter.shared.setMuted(micMuted)
            }
            #endif
        }
    }
    var soundMuted = false
    @ObservationIgnored var wasMicOpenBeforeDeafen = false
    var isServerMuted = false
    var cameraEnabled = false
    // the front camera's own preview is mirrored, the back camera's is not. a new call starts on
    // the front one, as its connection does
    var isUsingFrontCamera = true
    var isSharingScreen = false
    // webcams and screen shares in the current voice channel, the own camera under the own id
    var videoTracks: [VoiceStreamKey: VideoTrackBox] = [:]
    // how the call's connection is doing, read every two seconds while in one
    var connectionQuality: ConnectionQuality?
    @ObservationIgnored var lastNetworkStats: VoiceConnection.NetworkStats?
    // how tall each stream is drawn right now, in pixels, by the tiles showing it
    @ObservationIgnored var videoTileHeights: [VoiceStreamKey: [UUID: CGFloat]] = [:]
    // the quality last asked of the server for each stream
    @ObservationIgnored var requestedLayers: [VoiceStreamKey: Int] = [:]

    var messageStores: [Int: ChannelMessagesStore] = [:]
    var threadStores: [Int: ChannelMessagesStore] = [:]
    var reconnectTask: Task<Void, Never>?
    var reconnectBannerTask: Task<Void, Never>?
    var pushToken: String?
    var hasRequestedPush = false
    var voice: VoiceConnection?
    var producerSubscriptions: (client: TRPCClient, ids: [Int])?
    @ObservationIgnored let soundboardPlayer = SoundboardPlayer()
    @ObservationIgnored let callSounds = CallSounds()
    // the call still waiting for its join sound, see playJoinSound
    @ObservationIgnored var joinSoundConnection: VoiceConnection?
    var screenCapture: ScreenCapture?
    // present when the call was joined with app audio on, see AppSettings.shareAppAudio
    var mixingDevice: MixingAudioDevice?

    // set by ServerListStore, which keeps the list of servers and allows voice on one at a time
    @ObservationIgnored var onAuthenticated: ((SessionStore) -> Void)?
    @ObservationIgnored var onWillJoinVoice: ((SessionStore) async -> Void)?

    init(address: ServerAddress?) {
        self.address = address
        phase = address.flatMap(CredentialStore.token(for:)) == nil ? .signedOut : .connecting
    }

    // before the first join there is no server name yet, the host stands in for it
    var displayName: String {
        if !serverName.isEmpty {
            return serverName
        }

        return address?.baseURL.host() ?? String(localized: "Server")
    }

    // what stands in for a server with no icon
    var initials: String {
        displayName
            .split(separator: " ")
            .prefix(3)
            .compactMap(\.first)
            .map(String.init)
            .joined()
    }

    // text channels and conversations with something unread, for the unreads inbox
    var unreadChannels: [Channel] {
        channels
            .filter { unreadCounts[$0.id, default: 0] > 0 && !isMuted($0.id) }
            .sorted { $0.position < $1.position }
    }

    // everyone on the server, without the deleted user placeholder or banned accounts
    var members: [PublicUser] {
        usersById.values.filter(\.isMember)
    }

    var onlineCount: Int {
        members.filter { $0.status == .online || $0.status == .idle }.count
    }

    // a muted channel never lights up the server, like discord
    // OWNER_ROLE_ID, which holds every permission whatever its list says
    private static let ownerRoleId = 1

    // what the account may do server wide, from its roles
    var ownPermissions: Set<String> {
        guard let roleIds = ownUser?.roleIds else {
            return []
        }

        return Set(roleIds.flatMap { rolesById[$0]?.permissions ?? [] })
    }

    var isOwner: Bool {
        ownUser?.roleIds.contains(Self.ownerRoleId) == true
    }

    // upstream's server, or this fork's from before it listed its features. false until /info says
    var isUpstreamServer: Bool {
        serverInfo.map { $0.features == nil } ?? false
    }

    func can(_ permission: Permission) -> Bool {
        if isOwner || ownPermissions.contains(permission.rawValue) {
            return true
        }

        // what this fork split off is still part of a wider permission on upstream's server
        guard isUpstreamServer, let upstream = permission.upstreamEquivalent else {
            return false
        }

        return ownPermissions.contains(upstream.rawValue)
    }

    // direct messages have their own pin permission, so pinning there can be allowed alone
    func canPin(in channelId: Int) -> Bool {
        can(isDirectMessage(channelId) ? .pinDmMessages : .pinMessages)
    }

    // useChannelCan on the web: public channels and direct messages are not bound by channel
    // permissions, in a private one view has to hold before anything else counts
    func can(_ permission: String, inChannel channelId: Int) -> Bool {
        guard !isOwner, let channel = channel(channelId), channel.private, !channel.isDm else {
            return true
        }

        let permissions = channelPermissions[channelId] ?? [:]

        if permissions["VIEW_CHANNEL"] == false {
            return false
        }

        return permissions[permission] == true
    }

    func applyChannelPermissions(_ map: [String: ChannelPermissions]) {
        channelPermissions = map.values.reduce(into: [:]) { result, entry in
            result[entry.channelId] = entry.permissions
        }
    }

    // the logo and description live in /info, read again after an admin changes them
    func refreshServerInfo() async {
        if let info = await fetchServerInfo() {
            serverInfo = info
            serverName = info.name
        }
    }

    // the client once the server knows who it is talking to. a screen opened straight after
    // launch, or during a reconnect, asks while the sign in is still under way and the server
    // turns that away as unauthenticated, so it waits that out, up to a few seconds
    func readyClient() async throws -> TRPCClient {
        var waited = 0

        while phase == .connecting || phase.isReconnecting, waited < 150 {
            try await Task.sleep(for: .milliseconds(100))
            waited += 1
        }

        guard phase == .connected, let client else {
            throw TRPCError(message: "Not connected to the server.", code: nil)
        }

        return client
    }

    // the settings screens call routes directly, these wait for the sign in to finish first
    func request<Output: Decodable>(_ path: String) async throws -> Output {
        let client = try await readyClient()

        return try await client.query(path)
    }

    func request<Input: Encodable, Output: Decodable>(_ path: String, _ input: Input) async throws -> Output {
        let client = try await readyClient()

        return try await client.query(path, input: input)
    }

    // tells the others in a channel or thread that this account is typing, throttled
    func signalTyping(channelId: Int, parentMessageId: Int?) {
        struct TypingInput: Encodable {
            let channelId: Int
            let parentMessageId: Int?
        }

        guard typing.shouldSignal(in: .init(channelId: channelId, parentMessageId: parentMessageId)) else {
            return
        }

        Task {
            try? await perform("messages.signalTyping", TypingInput(channelId: channelId, parentMessageId: parentMessageId))
        }
    }

    // upstream replaced togglePin with setPinned in 0.0.35. this fork and older ones have only the
    // toggle, which a missing setPinned falls back to
    func setPinned(_ pinned: Bool, messageId: Int) async throws {
        struct PinnedInput: Encodable {
            let messageId: Int
            let pinned: Bool
        }

        if serverInfo?.features == nil {
            do {
                try await perform("messages.setPinned", PinnedInput(messageId: messageId, pinned: pinned))
                return
            } catch let error as TRPCError where error.isMissingRoute {}
        }

        try await perform("messages.togglePin", ["messageId": messageId])
    }

    func perform<Input: Encodable>(_ path: String, _ input: Input) async throws {
        let client = try await readyClient()

        try await client.mutation(path, input: input)
    }

    func perform<Input: Encodable, Output: Decodable>(_ path: String, _ input: Input) async throws -> Output {
        let client = try await readyClient()

        return try await client.mutation(path, input: input)
    }

    // MARK: server emoji

    // for actions with no screen of their own to report on, like a reaction tap
    func showError(_ error: Error) {
        toastMessage = error.localizedDescription
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3))

            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    func isChannelVisible(_ channelId: Int) -> Bool {
        messageStores[channelId]?.isVisible == true
    }

    func messages(for channelId: Int) -> ChannelMessagesStore {
        if let store = messageStores[channelId] {
            return store
        }

        let store = ChannelMessagesStore(channelId: channelId, scope: .channel, session: self)

        messageStores[channelId] = store

        return store
    }

    func thread(for parent: Message) -> ChannelMessagesStore {
        if let store = threadStores[parent.id] {
            return store
        }

        let store = ChannelMessagesStore(
            channelId: parent.channelId,
            scope: .thread(parentMessageId: parent.id),
            session: self
        )

        threadStores[parent.id] = store

        return store
    }

    func toggleReaction(messageId: Int, emoji: String) async throws {
        guard let client else {
            return
        }

        struct ReactionInput: Encodable {
            let messageId: Int
            let emoji: String
        }

        // shown at once in every list holding the message, the chat and a thread alike
        let stores = (Array(messageStores.values) + Array(threadStores.values)).filter { store in
            store.messages.contains { $0.id == messageId }
        }
        var serverReactions: [MessageReaction] = []

        if let store = stores.first, let message = store.messages.first(where: { $0.id == messageId }) {
            serverReactions = message.reactions
        }

        let isMine = serverReactions.contains { $0.emoji == emoji && $0.userId == ownUserId }

        for store in stores {
            store.setPendingReaction(emoji, isMine: !isMine, on: messageId)
        }

        do {
            try await client.mutation("messages.toggleReaction", input: ReactionInput(messageId: messageId, emoji: emoji))
        } catch {
            for store in stores {
                store.dropPendingReaction(emoji, on: messageId, serverReactions: serverReactions)
            }

            throw error
        }

        // what the mac's menus offer first, discord's frequently used
        FrequentExpressions.use(emoji: emoji)
    }

    func deleteTemporaryFile(_ file: TemporaryFile) async {
        try? await client?.mutation("files.deleteTemporary", input: ["fileId": file.id])
    }

    func markAsRead(_ channelId: Int) async {
        guard let client, unreadCounts[channelId, default: 0] > 0 else {
            return
        }

        unreadCounts[channelId] = 0

        try? await client.mutation("channels.markAsRead", input: ["channelId": channelId])
    }

    // the inbox's mentions go too. a channel whose only mention is in a thread has no unread
    // count, so its read state is set straight rather than through markAsRead
    func markAllAsRead() async {
        guard let client else {
            return
        }

        let mentioned = (try? await mentions()) ?? []
        var channelIds = Set(mentioned.map(\.channelId))

        for channel in unreadChannels where !channel.isDm {
            channelIds.insert(channel.id)
        }

        for channelId in channelIds {
            unreadCounts[channelId] = 0

            try? await client.mutation("channels.markAsRead", input: ["channelId": channelId])
        }
    }

    func mentions() async throws -> [Message] {
        guard let client else {
            return []
        }

        struct MentionsInput: Encodable {}

        let page: MentionsPage = try await client.query("messages.getMentions", input: MentionsInput())

        return page.messages
    }

}
