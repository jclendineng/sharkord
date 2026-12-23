import Foundation

// the connection: joining the server, applying what it sends, the live subscriptions and
// reconnecting after a drop
extension SessionStore {
    func connect(_ address: ServerAddress, token: String) async {
        // a server added before plain http was refused, its token never goes out unencrypted
        guard !address.isInsecure else {
            signOut(message: ServerAddress.insecureMessage)
            return
        }

        self.address = address
        self.token = token

        if !phase.isReconnecting {
            phase = .connecting
        }

        client?.close()

        let client = TRPCClient(wsURL: address.webSocketURL, token: token)

        client.onClose = { [weak self, weak client] reason in
            guard let self, let client, client === self.client else {
                return
            }

            self.handleClose(reason)
        }

        self.client = client
        FileTokens.shared.setClient(client, for: address.baseURL.host() ?? "")

        do {
            try await client.connect()

            let handshake: Handshake = try await client.query("others.handshake")

            if handshake.hasPassword {
                phase = .needsServerPassword(handshakeHash: handshake.handshakeHash)
                return
            }

            try await join(handshakeHash: handshake.handshakeHash, password: nil, on: client)
        } catch let error as TRPCError where error.refusesSignIn {
            // a connection replaced meanwhile, coming back to the app while reconnecting, is
            // not a reason to sign out of the one that took over
            guard client === self.client else {
                return
            }

            // the server answered and refused, retrying with the same token will not help
            signOut(message: error.message)
        } catch {
            // a socket that closed has already been told to handleClose, a second reconnect here
            // counted every drop twice
            guard client === self.client, !client.isClosed else {
                return
            }

            scheduleReconnect()
        }
    }

    // on the socket the handshake ran on: the server keeps the hash per socket, and a newer
    // connection started meanwhile refused it as invalid
    func join(handshakeHash: String, password: String?, on client: TRPCClient) async throws {
        guard client === self.client else {
            return
        }

        struct JoinInput: Encodable {
            let handshakeHash: String
            let password: String?
        }

        let data = try await client.rawQuery(
            "others.joinServer",
            input: JoinInput(handshakeHash: handshakeHash, password: password)
        )

        guard client === self.client else {
            return
        }

        let result = try JSONDecoder().decode(JoinResult.self, from: data)

        apply(result)

        if let address {
            JoinSnapshot.save(data, for: address)
        }

        // the chats loaded before this connection, which missed whatever arrived while there was
        // none. one loaded from here on, such as a chat a tapped notification opened on launch,
        // goes out on this connection with the subscriptions listening, and reloading it would
        // only fetch it twice
        let stores = Array(messageStores.values) + Array(threadStores.values)
        let missedStores = stores.filter(\.hasLoaded)

        phase = .connected
        hideReconnectingBanner()

        subscribe(client)

        // none of these needs another's answer, so they go out together rather than one round
        // trip after the next, the direct messages and friends no longer waiting at the back
        async let info = fetchServerInfo()
        async let directMessages: Void = loadDirectMessages()
        async let renewedToken: Void = refreshToken()
        async let personalSettings: Void = loadPersonalSettings()
        async let friends: Void = loadFriends()

        if case .awaitingRejoin(let channelId) = callPhase {
            callPhase = .idle
            await joinVoice(channelId)
        }

        // a failed fetch keeps what the snapshot had, the icon stays rather than going blank
        if let freshInfo = await info {
            serverInfo = freshInfo
        }

        // push waits for the info, on a first sign in there is no snapshot to say whether the
        // server offers it and asking early gave up for the whole session
        async let push: Void = enablePushIfAvailable()

        _ = await (directMessages, push, renewedToken, personalSettings, friends)

        for store in missedStores {
            await store.reload()
        }
    }

    func fetchServerInfo() async -> ServerInfo? {
        guard let address, let data = try? await AuthAPI.fetchInfoData(address) else {
            return nil
        }

        JoinSnapshot.saveInfo(data, for: address)

        return try? JSONDecoder().decode(ServerInfo.self, from: data)
    }

    // the server as a join describes it, from the live join or the last one kept on disk
    func apply(_ result: JoinResult) {
        serverName = result.serverName
        serverVersion = result.serverVersion
        serverId = result.serverId
        lastChannelId = address.flatMap(CredentialStore.lastChannelId(for:))
        pinnedChannelIds = address.map(CredentialStore.pinnedChannelIds(for:)) ?? []
        hidesMutedChannels = address.map(CredentialStore.hidesMutedChannels(for:)) ?? false
        namesHiddenChannelIds = address.map(CredentialStore.namesHiddenChannelIds(for:)) ?? []
        deviceBlockedUserIds = address.map(CredentialStore.deviceBlockedUserIds(for:)) ?? []
        ownUserId = result.ownUserId
        ownUserHasPassword = result.ownUserPasswordSet ?? true
        categories = result.categories
        channels = result.channels
        usersById = Dictionary(uniqueKeysWithValues: result.users.map { ($0.id, $0) })
        // joining is what makes this account online, whatever the list said a moment before
        usersById[result.ownUserId]?.status = .online
        // the user bar's status at once, users.getPresence confirms it a moment later
        ownCustomStatus = usersById[result.ownUserId]?.customStatus
        rolesById = Dictionary(uniqueKeysWithValues: result.roles.map { ($0.id, $0) })
        customEmojis = result.emojis
        stickers = result.stickers ?? []
        sounds = result.sounds ?? []
        settings = result.publicSettings
        directMessagesComeWithJoin = result.directMessages != nil

        if let conversations = result.directMessages {
            directMessages = conversations.filter(\.isOpen)
            closedDirectMessages = Dictionary(
                uniqueKeysWithValues: conversations.filter { !$0.isOpen }.map { ($0.channelId, $0) }
            )
        }

        applyChannelPermissions(result.channelPermissions ?? [:])
        unreadCounts = Dictionary(
            uniqueKeysWithValues: result.readStates.compactMap { key, count in
                Int(key).map { ($0, count) }
            }
        )
        voiceUsers = result.voiceMap.reduce(into: [:]) { map, entry in
            guard let channelId = Int(entry.key), !entry.value.users.isEmpty else {
                return
            }

            map[channelId] = entry.value.users.reduce(into: [:]) { users, user in
                if let userId = Int(user.key) {
                    users[userId] = user.value
                }
            }
        }
    }

    private func showReconnectingBannerLater() {
        guard reconnectBannerTask == nil else {
            return
        }

        reconnectBannerTask = Task {
            try? await Task.sleep(for: .seconds(2))

            if !Task.isCancelled, phase.isReconnecting {
                showsReconnectingBanner = true
            }
        }
    }

    func hideReconnectingBanner() {
        reconnectBannerTask?.cancel()
        reconnectBannerTask = nil
        showsReconnectingBanner = false
    }

    // a token lives a week from when it was issued, renewing it on every connect keeps a
    // device that is in use signed in. an older server without sessions just says no
    private func refreshToken() async {
        guard let client, let address else {
            return
        }

        struct NoInput: Encodable {}

        guard let refreshed: RefreshedToken = try? await client.mutation("sessions.refreshToken", input: NoInput()) else {
            return
        }

        token = refreshed.token
        CredentialStore.save(token: refreshed.token, for: address)
    }

    private func subscribe(_ client: TRPCClient) {
        client.subscribe("messages.onNew") { [weak self] (message: Message) in
            self?.receive(message)
        }

        client.subscribe("messages.onUpdate") { [weak self] (message: Message) in
            self?.storesShowing(channelId: message.channelId).forEach { $0.update(message) }
        }

        client.subscribe("messages.onDelete") { [weak self] (event: MessageDeletedEvent) in
            self?.storesShowing(channelId: event.channelId).forEach { $0.remove(event.messageId) }
        }

        client.subscribe("others.onServerSettingsUpdate") { [weak self] (settings: PublicSettings) in
            self?.settings = settings
        }

        client.subscribe("channels.onPermissionsUpdate") { [weak self] (map: [String: ChannelPermissions]) in
            self?.applyChannelPermissions(map)
        }

        client.subscribe("messages.onTyping") { [weak self] (event: TypingEvent) in
            guard let self, event.userId != self.ownUserId else {
                return
            }

            self.typing.add(event.userId, in: .init(channelId: event.channelId, parentMessageId: event.parentMessageId))
        }

        client.subscribe("messages.onThreadReplyCountUpdate") { [weak self] (update: ThreadReplyCountUpdate) in
            self?.messageStores[update.channelId]?.updateReplyCount(messageId: update.messageId, replyCount: update.replyCount)
        }

        if directMessagesComeWithJoin {
            client.subscribe("dms.onConversationUpdate") { [weak self] (conversation: DirectMessageConversation) in
                self?.applyDirectMessage(conversation)
            }
        } else {
            client.subscribe("dms.onConversationOpen") { [weak self] (_: OpenedDirectMessage) in
                Task { await self?.loadDirectMessages() }
            }
        }

        client.subscribe("friends.onUpdate") { [weak self] (_: FriendshipUpdate) in
            Task { await self?.loadFriends() }
        }

        // joins, creates and updates come in on separate subscriptions, so under load one can
        // overtake another: a join or create taken before a rename can land after it. a known
        // user's profile is only ever changed by an update, a join only brings the status
        client.subscribe("users.onJoin") { [weak self] (user: PublicUser) in
            guard let self else { return }

            let status = user.status ?? .online

            if usersById[user.id] != nil {
                usersById[user.id]?.status = status
            } else {
                var joined = user

                joined.status = status
                usersById[user.id] = joined
            }
        }

        client.subscribe("users.onCreate") { [weak self] (user: PublicUser) in
            guard let self, usersById[user.id] == nil else { return }

            usersById[user.id] = user
        }

        // a profile change carries no status, the one already known still holds
        client.subscribe("users.onUpdate") { [weak self] (user: PublicUser) in
            var updated = user

            updated.status = updated.status ?? self?.usersById[user.id]?.status
            self?.usersById[user.id] = updated
        }

        client.subscribe("users.onDelete") { [weak self] (event: UserDeletedEvent) in
            self?.usersById[event.userId] = nil
        }

        for path in ["emojis.onCreate", "emojis.onUpdate"] {
            client.subscribe(path) { [weak self] (emoji: CustomEmoji) in
                guard let self else {
                    return
                }

                if let index = self.customEmojis.firstIndex(where: { $0.id == emoji.id }) {
                    self.customEmojis[index] = emoji
                } else {
                    self.customEmojis.append(emoji)
                }
            }
        }

        client.subscribe("emojis.onDelete") { [weak self] (emojiId: Int) in
            self?.customEmojis.removeAll { $0.id == emojiId }
        }

        for path in ["stickers.onCreate", "stickers.onUpdate"] {
            client.subscribe(path) { [weak self] (sticker: Sticker) in
                guard let self else {
                    return
                }

                if let index = self.stickers.firstIndex(where: { $0.id == sticker.id }) {
                    self.stickers[index] = sticker
                } else {
                    self.stickers.append(sticker)
                }
            }
        }

        client.subscribe("stickers.onDelete") { [weak self] (stickerId: Int) in
            self?.stickers.removeAll { $0.id == stickerId }
        }

        for path in ["soundboard.onCreate", "soundboard.onUpdate"] {
            client.subscribe(path) { [weak self] (sound: SoundboardSound) in
                guard let self else {
                    return
                }

                if let index = self.sounds.firstIndex(where: { $0.id == sound.id }) {
                    self.sounds[index] = sound
                } else {
                    self.sounds.append(sound)
                }
            }
        }

        client.subscribe("soundboard.onDelete") { [weak self] (soundId: Int) in
            self?.sounds.removeAll { $0.id == soundId }
        }

        for path in ["roles.onCreate", "roles.onUpdate"] {
            client.subscribe(path) { [weak self] (role: Role) in
                self?.rolesById[role.id] = role
            }
        }

        client.subscribe("roles.onDelete") { [weak self] (roleId: Int) in
            self?.rolesById[roleId] = nil
        }

        for path in ["categories.onCreate", "categories.onUpdate"] {
            client.subscribe(path) { [weak self] (category: ChannelCategory) in
                guard let self else {
                    return
                }

                if let index = self.categories.firstIndex(where: { $0.id == category.id }) {
                    self.categories[index] = category
                } else {
                    self.categories.append(category)
                }
            }
        }

        client.subscribe("categories.onDelete") { [weak self] (categoryId: Int) in
            self?.categories.removeAll { $0.id == categoryId }
        }

        client.subscribe("users.onLeave") { [weak self] (userId: Int) in
            self?.usersById[userId]?.status = .offline
        }

        for path in ["channels.onCreate", "channels.onUpdate"] {
            client.subscribe(path) { [weak self] (channel: Channel) in
                self?.upsert(channel)
            }
        }

        client.subscribe("channels.onDelete") { [weak self] (channelId: Int) in
            self?.channels.removeAll { $0.id == channelId }
            // a group left, which no conversation update reaches
            self?.directMessages.removeAll { $0.channelId == channelId }
            self?.closedDirectMessages[channelId] = nil
        }

        client.subscribe("voice.onJoin") { [weak self] (event: VoiceJoinEvent) in
            self?.followServerMute(event)
            self?.playSoundForOthers(event.userId, in: event.channelId, state: event.state)
            self?.setVoiceUser(event.userId, in: event.channelId, state: event.state)
        }

        client.subscribe("voice.onUpdateState") { [weak self] (event: VoiceJoinEvent) in
            self?.followServerMute(event)
            self?.followServerStreamChanges(event)
            self?.playSoundForOthers(event.userId, in: event.channelId, state: event.state)
            self?.setVoiceUser(event.userId, in: event.channelId, state: event.state)
        }

        client.subscribe("voice.onLeave") { [weak self] (event: VoiceLeaveEvent) in
            guard let self else {
                return
            }

            self.playSoundForOthers(event.userId, in: event.channelId, state: nil)
            self.setVoiceUser(event.userId, in: event.channelId, state: nil)

            if event.userId != self.ownUserId, event.channelId == self.currentVoiceChannelId {
                self.voice?.closeConsumers(of: event.userId)
            }

            // removed by the server, from another device or by a moderator
            if event.userId == self.ownUserId, event.channelId == self.currentVoiceChannelId, !self.isJoiningVoice {
                self.stopVoice()

                if event.takenOver == true {
                    self.voiceTakenOverChannelId = event.channelId
                }
            }

            // the device that took the call over hung up, there is nothing left to reconnect from
            let isOwnLeave = event.userId == self.ownUserId && event.takenOver != true
            let isInVoiceElsewhere = self.voiceUsers.values.contains { $0[event.userId] != nil }

            if isOwnLeave, !isInVoiceElsewhere {
                self.voiceTakenOverChannelId = nil
            }
        }

        client.subscribe("voice.onReaction") { [weak self] (event: VoiceReactionEvent) in
            guard let self, event.channelId == self.currentVoiceChannelId else {
                return
            }

            self.showVoiceReaction(event.emoji, from: event.userId)
        }

        // deafened, a sound is not heard either, as discord's
        client.subscribe("voice.onSound") { [weak self] (event: VoiceSoundEvent) in
            guard let self, event.channelId == self.currentVoiceChannelId, !self.soundMuted else {
                return
            }

            guard let sound = self.sounds.first(where: { $0.id == event.soundId }) else {
                return
            }

            self.previewSound(sound)
        }

        client.subscribe("voice.onMoved") { [weak self] (event: VoiceMovedEvent) in
            guard let self, event.fromChannelId == self.currentVoiceChannelId else {
                return
            }

            Task {
                await self.leaveVoice(playsSound: false)
                await self.joinVoice(event.channelId)
            }
        }

        client.subscribe("channels.onReadStateUpdate") { [weak self] (update: ReadStateUpdate) in
            self?.unreadCounts[update.channelId] = update.count
        }

        // pinned or unpinned on another device of this account
        client.subscribe("channels.onPinsUpdate") { [weak self] (channelIds: [Int]) in
            self?.applyPins(channelIds)
        }

        client.subscribe("channels.onReadStateDelta") { [weak self] (delta: ReadStateDelta) in
            guard let self else {
                return
            }

            self.unreadCounts[delta.channelId, default: 0] += delta.delta

            // only while the app is in front: a mac left open behind other windows read every
            // message as it came, and the account's other devices never saw it unread
            if self.messageStores[delta.channelId]?.isVisible == true, Platform.isAppActive {
                Task { await self.markAsRead(delta.channelId) }
            }
        }
    }

    private func receive(_ message: Message) {
        storesShowing(channelId: message.channelId).forEach { $0.insert(message) }

        if let userId = message.userId {
            typing.remove(userId, from: .init(channelId: message.channelId, parentMessageId: message.parentMessageId))
        }

        guard channel(message.channelId)?.isDm == true, message.parentMessageId == nil else {
            return
        }

        // keeps the conversation list sorted by latest activity without refetching it. mutated
        // in place, so a message does not rebuild the whole list and copy it on assignment
        if let index = directMessages.firstIndex(where: { $0.channelId == message.channelId }) {
            let conversation = directMessages[index]

            directMessages[index] = DirectMessageConversation(
                channelId: conversation.channelId,
                userId: conversation.userId,
                pluginId: conversation.pluginId,
                lastMessageAt: message.createdAt,
                lastMessagePreview: HTMLText.plainText(from: message.content ?? ""),
                lastMessageUserId: message.userId,
                group: conversation.group
            )
            directMessages.sort { $0.lastMessageAt > $1.lastMessageAt }
        } else if var closed = closedDirectMessages[message.channelId] {
            // upstream sends no update when a closed conversation gets a message
            closed.lastMessageAt = message.createdAt
            closed.lastMessagePreview = HTMLText.plainText(from: message.content ?? "")
            closed.lastMessageUserId = message.userId
            applyDirectMessage(closed)
        } else {
            Task { await loadDirectMessages() }
        }
    }

    private func storesShowing(channelId: Int) -> [ChannelMessagesStore] {
        let threads = threadStores.values.filter { $0.channelId == channelId }

        return (messageStores[channelId].map { [$0] } ?? []) + threads
    }

    private func upsert(_ channel: Channel) {
        if let index = channels.firstIndex(where: { $0.id == channel.id }) {
            channels[index] = channel
        } else {
            channels.append(channel)
        }
    }

    private func handleClose(_ reason: TRPCClient.CloseReason) {
        switch reason {
        case .closedByClient:
            return
        // the server refused the token: a week unopened, signed out elsewhere or a password
        // change. retrying it only ever showed reconnecting, so it signs in again instead
        case .connectionLost(let code, _) where code == TRPCClient.unauthorizedCloseCode:
            signOut(message: String(localized: "Your session has ended. Sign in again."))
        // the token went with the kick, so a reconnect could only be refused, and the reason
        // would never be seen. the web shows the same on its disconnected screen
        case .connectionLost(let code, let reason) where TRPCClient.kickedCloseCodes.contains(code):
            signOut(message: reason.isEmpty
                ? String(localized: "You were kicked from the server.")
                : String(localized: "You were kicked from the server: \(reason)"))
        case .connectionLost(let code, let reason) where TRPCClient.bannedCloseCodes.contains(code):
            signOut(message: reason.isEmpty
                ? String(localized: "You were banned from the server.")
                : String(localized: "You were banned from the server: \(reason)"))
        case .serverRequestedReconnect, .connectionLost:
            scheduleReconnect()
        }
    }

    func scheduleReconnect() {
        guard let address, let token else {
            return
        }

        if let channelId = currentVoiceChannelId {
            stopVoice()
            callPhase = .awaitingRejoin(channelId)
        }

        var attempt = 1

        if case .reconnecting(let previous) = phase {
            attempt = previous + 1
        }

        phase = .reconnecting(attempt: attempt)
        showReconnectingBannerLater()

        // the first retry is immediate, a socket ios dropped in the background usually comes
        // straight back, only repeated failures back off
        let delay = attempt == 1 ? 0 : min(pow(2, Double(attempt - 2)), 30)

        reconnectTask?.cancel()
        reconnectTask = Task {
            try? await Task.sleep(for: .seconds(delay))

            guard !Task.isCancelled else {
                return
            }

            await connect(address, token: token)
        }
    }
}
