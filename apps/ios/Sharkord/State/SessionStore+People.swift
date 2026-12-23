import Foundation

// friends, blocks, moderation of a member and direct messages
extension SessionStore {
    // a server from before friends simply has none
    func loadFriends() async {
        guard let client, let lists: FriendLists = try? await client.query("friends.get") else {
            return
        }

        friendLists = lists
    }

    func friendStatus(with userId: Int) -> FriendStatus {
        if friendLists.friends.contains(userId) {
            return .friends
        }

        if friendLists.incoming.contains(userId) {
            return .incoming
        }

        if friendLists.outgoing.contains(userId) {
            return .outgoing
        }

        return .none
    }

    // the server's blocks where it keeps them, this device's on a server that doesn't
    var blockedUserIds: [Int] {
        supports(.blocking) ? friendLists.blocked : deviceBlockedUserIds
    }

    func isBlocked(_ userId: Int) -> Bool {
        blockedUserIds.contains(userId)
    }

    func setBlocked(_ blocked: Bool, userId: Int) async {
        if supports(.blocking) {
            await changeFriendship(blocked ? "block" : "unblock", with: userId)
            return
        }

        deviceBlockedUserIds.removeAll { $0 == userId }

        if blocked {
            deviceBlockedUserIds.append(userId)
        }

        if let address {
            CredentialStore.setDeviceBlockedUserIds(deviceBlockedUserIds, for: address)
        }
    }

    // from the members screen and from a member's menu. an empty reason is sent as none, which
    // the kicked person's screen words as no reason given
    func kick(userId: Int, reason: String) async throws {
        struct KickInput: Encodable {
            let userId: Int
            let reason: String?
        }

        try await perform("users.kick", KickInput(userId: userId, reason: Self.moderationReason(reason)))
    }

    func ban(userId: Int, reason: String, banIps: Bool) async throws {
        struct BanInput: Encodable {
            let userId: Int
            let reason: String?
            let banIps: Bool
        }

        try await perform("users.ban", BanInput(userId: userId, reason: Self.moderationReason(reason), banIps: banIps))
    }

    private static func moderationReason(_ reason: String) -> String? {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)

        return trimmed.isEmpty ? nil : trimmed
    }

    // request, accept, remove, block or unblock, then the list as the server has it
    func changeFriendship(_ action: String, with userId: Int) async {
        do {
            try await perform("friends.\(action)", ["userId": userId])
            await loadFriends()
        } catch {
            showError(error)
        }
    }

    func loadDirectMessages() async {
        guard let client, settings?.directMessagesEnabled == true, !directMessagesComeWithJoin else {
            return
        }

        if let conversations: [DirectMessageConversation] = try? await client.query("dms.get") {
            directMessages = conversations
        }
    }

    // upstream's dms.onConversationUpdate, an opened or closed conversation
    func applyDirectMessage(_ conversation: DirectMessageConversation) {
        directMessages.removeAll { $0.channelId == conversation.channelId }

        guard conversation.isOpen else {
            closedDirectMessages[conversation.channelId] = conversation
            return
        }

        closedDirectMessages[conversation.channelId] = nil

        directMessages.append(conversation)
        directMessages.sort { $0.lastMessageAt > $1.lastMessageAt }
    }

    // returns the existing conversation when there already is one with this user
    func openDirectMessage(with userId: Int) async throws -> Int {
        guard let client else {
            throw TRPCError(message: "Not connected to the server.", code: nil)
        }

        let opened: OpenedDirectMessage = try await client.mutation("dms.open", input: ["userId": userId])

        await loadDirectMessages()

        return opened.channelId
    }

    // out of a group, it leaves the list and the chat if it is open
    func leaveGroup(_ channelId: Int) async {
        do {
            try await perform("dms.leaveGroup", ["channelId": channelId])
            await loadDirectMessages()
        } catch {
            showError(error)
        }
    }

    // a group conversation's details, nil for two people
    func group(for channelId: Int) -> GroupInfo? {
        directMessages.first { $0.channelId == channelId }?.group
    }

    // what a conversation is called: the other person, or a group's name, or its people
    // a direct message's channel is named after its two ids, "DM - 2:5", which means nothing to
    // anyone: it goes by the person or group instead
    func isDirectMessage(_ channelId: Int) -> Bool {
        channel(channelId)?.isDm == true || directMessages.contains { $0.channelId == channelId }
    }

    func placeName(channelId: Int, channelName: String) -> String {
        isDirectMessage(channelId) ? conversationTitle(for: channelId) : channelName
    }

    func conversationTitle(for channelId: Int) -> String {
        if let group = group(for: channelId) {
            if let name = group.name, !name.isEmpty {
                return name
            }

            let names = group.memberIds.compactMap { usersById[$0]?.name }

            return names.isEmpty ? String(localized: "Group") : names.joined(separator: ", ")
        }

        // a plugin goes by its id, as its messages do
        return directMessagePartner(for: channelId)?.name
            ?? directMessages.first { $0.channelId == channelId }?.pluginId
            ?? String(localized: "Direct Message")
    }

    func directMessagePartner(for channelId: Int) -> PublicUser? {
        directMessages
            .first { $0.channelId == channelId }
            .flatMap(\.userId)
            .flatMap { usersById[$0] }
    }
}
