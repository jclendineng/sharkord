import Foundation

// how channels are listed for this person: pins, notification levels, hidden names, the
// default channel and the sections the channel list draws
extension SessionStore {
    // whether the server settings screen has anything to show this account
    var canManageServer: Bool {
        isOwner || Permission.allCases.contains { $0.isAdmin && ownPermissions.contains($0.rawValue) }
    }

    var hasUnreadChannels: Bool {
        channels.contains { !$0.isDm && !isMuted($0.id) && unreadCounts[$0.id, default: 0] > 0 }
    }

    func notificationLevel(for channelId: Int) -> ChannelNotificationLevel {
        // a mute that has run out is the default again
        if let end = mutedUntil[channelId], Double(end) / 1000 <= Date().timeIntervalSince1970 {
            return .mentions
        }

        return notificationLevels[channelId] ?? .mentions
    }

    func isMuted(_ channelId: Int) -> Bool {
        notificationLevel(for: channelId) == .none
    }

    func isPinned(_ channelId: Int) -> Bool {
        pinnedChannelIds.contains(channelId)
    }

    func togglePinned(_ channelId: Int) {
        guard let address else {
            return
        }

        let pinned = !isPinned(channelId)
        let previous = pinnedChannelIds

        if pinned {
            pinnedChannelIds.append(channelId)
        } else {
            pinnedChannelIds.removeAll { $0 == channelId }
        }

        CredentialStore.setPinnedChannelIds(pinnedChannelIds, for: address)

        // a server that keeps no pins leaves them on this device alone
        guard let client, supports(.pinnedChannels) else {
            return
        }

        Task {
            do {
                try await client.mutation("channels.setPinned", input: PinInput(channelId: channelId, pinned: pinned))
            } catch {
                pinnedChannelIds = previous
                CredentialStore.setPinnedChannelIds(previous, for: address)
                showError(error)
            }
        }
    }

    private struct PinInput: Encodable {
        let channelId: Int
        let pinned: Bool
    }

    func applyPins(_ channelIds: [Int]) {
        pinnedChannelIds = channelIds

        if let address {
            CredentialStore.setPinnedChannelIds(channelIds, for: address)
        }
    }

    // the server's pins win, except the first time, when this device's own go up to it so the
    // ones pinned before it kept them are not lost
    func loadPins() async {
        guard let client, let address, supports(.pinnedChannels),
              let serverPins: [Int] = try? await client.query("channels.getPins") else {
            return
        }

        guard !CredentialStore.hasUploadedPins(for: address) else {
            applyPins(serverPins)
            return
        }

        let devicePins = pinnedChannelIds.filter { !serverPins.contains($0) }

        for channelId in devicePins {
            try? await client.mutation("channels.setPinned", input: PinInput(channelId: channelId, pinned: true))
        }

        CredentialStore.setHasUploadedPins(for: address)

        if let merged: [Int] = try? await client.query("channels.getPins") {
            applyPins(merged)
        }
    }

    // every channel of a category, the pinned and hidden ones too, which a category's settings reach
    func channelIds(in categoryId: Int) -> [Int] {
        channels
            .filter { !$0.isDm && $0.categoryId == categoryId }
            .map(\.id)
    }

    // what every one of them is set to, nil when they differ
    func sharedNotificationLevel(of channelIds: [Int]) -> ChannelNotificationLevel? {
        let levels = Set(channelIds.map(notificationLevel(for:)))

        return levels.count == 1 ? levels.first : nil
    }

    func hidesNames(in channelId: Int) -> Bool {
        namesHiddenChannelIds.contains(channelId)
    }

    func toggleHidesNames(in channelId: Int) {
        guard let address else {
            return
        }

        if hidesNames(in: channelId) {
            namesHiddenChannelIds.removeAll { $0 == channelId }
        } else {
            namesHiddenChannelIds.append(channelId)
        }

        CredentialStore.setNamesHiddenChannelIds(namesHiddenChannelIds, for: address)
    }

    // sharkord://channel?server=…&channel=…, which the app opens on any server it is signed in to
    func link(to channelId: Int) -> URL? {
        guard let address else {
            return nil
        }

        var components = URLComponents()
        components.scheme = "sharkord"
        components.host = "channel"
        components.queryItems = [
            URLQueryItem(name: "server", value: address.baseURL.absoluteString),
            URLQueryItem(name: "channel", value: String(channelId))
        ]

        return components.url
    }

    func setHidesMutedChannels(_ hides: Bool) {
        guard let address else {
            return
        }

        hidesMutedChannels = hides
        CredentialStore.setHidesMutedChannels(hides, for: address)
    }

    func setNotificationLevel(_ level: ChannelNotificationLevel, for channelId: Int, muteForMinutes: Int? = nil) async {
        guard let client else {
            return
        }

        struct LevelInput: Encodable {
            let channelId: Int
            let level: ChannelNotificationLevel
            let muteForMinutes: Int?
        }

        let previous = notificationLevels[channelId]
        let previousEnd = mutedUntil[channelId]

        notificationLevels[channelId] = level == .mentions ? nil : level
        mutedUntil[channelId] = muteForMinutes.map { Int((Date().timeIntervalSince1970 + Double($0) * 60) * 1000) }

        // a server without them leaves the level on this device until the app is closed
        guard supports(.channelNotifications) else {
            return
        }

        do {
            try await client.mutation(
                "notifications.setChannelSetting",
                input: LevelInput(channelId: channelId, level: level, muteForMinutes: muteForMinutes)
            )
        } catch {
            notificationLevels[channelId] = previous
            mutedUntil[channelId] = previousEnd
            showError(error)
        }
    }

    // muted, and until when if it is for a while
    func muteEnd(for channelId: Int) -> Date? {
        guard isMuted(channelId), let end = mutedUntil[channelId] else {
            return nil
        }

        return Date(timeIntervalSince1970: Double(end) / 1000)
    }

    // the channel opened last on this server, like discord, or the first text channel
    var defaultChannelId: Int? {
        let textChannels = channelSections
            .flatMap(\.channels)
            .filter { $0.type == .text }

        if let lastChannelId, textChannels.contains(where: { $0.id == lastChannelId }) {
            return lastChannelId
        }

        return textChannels.first?.id
    }

    func rememberChannel(_ channelId: Int) {
        guard let address, channel(channelId)?.isDm == false else {
            return
        }

        lastChannelId = channelId
        CredentialStore.setLastChannelId(channelId, for: address)
    }

    var channelSections: [ChannelSection] {
        let serverChannels = channels
            .filter { !$0.isDm && !(hidesMutedChannels && isMuted($0.id)) }
            .sorted { $0.position < $1.position }

        var sections: [ChannelSection] = []
        let pinned = pinnedChannelIds.compactMap { id in serverChannels.first { $0.id == id } }

        if !pinned.isEmpty {
            sections.append(ChannelSection(id: -2, title: "Pinned", channels: pinned))
        }
        // a pinned channel moves to the top rather than showing twice
        let uncategorized = serverChannels.filter { $0.categoryId == nil && !isPinned($0.id) }

        if !uncategorized.isEmpty {
            sections.append(ChannelSection(id: -1, title: nil, channels: uncategorized))
        }

        for category in categories.sorted(by: { $0.position < $1.position }) {
            let categoryChannels = serverChannels.filter { $0.categoryId == category.id && !isPinned($0.id) }

            sections.append(ChannelSection(id: category.id, title: category.name, channels: categoryChannels))
        }

        return sections
    }

    var ownUser: PublicUser? {
        ownUserId.flatMap { usersById[$0] }
    }

    var directMessagesUnreadCount: Int {
        directMessages.reduce(0) { $0 + unreadCounts[$1.channelId, default: 0] }
    }

    func channel(_ channelId: Int) -> Channel? {
        channels.first { $0.id == channelId }
    }

    // discord style: a name takes the color of the first colored role the user has
    func roleColor(for user: PublicUser?) -> String? {
        displayRole(for: user)?.color
    }

    // the role someone shows as, their highest ranked one with a colour of its own: it colours
    // their name and heads their group in the member list. picked directly rather than sorting
    // the list, which ran for every member and every message row
    func displayRole(for user: PublicUser?) -> Role? {
        guard let user else {
            return nil
        }

        var display: Role?

        for roleId in user.roleIds {
            guard let role = rolesById[roleId], role.color.lowercased() != "#ffffff" else {
                continue
            }

            if let current = display, !Role.ranksAbove(role, current) {
                continue
            }

            display = role
        }

        return display
    }

    func customEmoji(named name: String) -> CustomEmoji? {
        customEmojis.first { $0.name == name }
    }

    // the frequent ones are kept for every server, so another server's custom emoji is among them
    func hasEmoji(_ value: String) -> Bool {
        EmojiCatalog.find(value) != nil || customEmoji(named: value) != nil
    }
}
