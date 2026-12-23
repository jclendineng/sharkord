import Foundation
import UserNotifications

// the signed in person's own account: presence, profile, password, devices, push and the
// personal settings the server keeps for them
extension SessionStore {
    func setAllowsDirectMessages(_ allows: Bool) async {
        guard let client else {
            return
        }

        allowsDirectMessages = allows

        do {
            try await client.mutation("users.updatePrivacy", input: ["allowDirectMessages": allows])
        } catch {
            allowsDirectMessages = !allows
            showError(error)
        }
    }

    // both are newer than some servers, which then simply keep the defaults
    func loadPersonalSettings() async {
        guard let client else {
            return
        }

        if let settings: [ChannelNotificationSetting] = try? await client.query("notifications.getChannelSettings") {
            notificationLevels = Dictionary(uniqueKeysWithValues: settings.map { ($0.channelId, $0.level) })
            mutedUntil = Dictionary(uniqueKeysWithValues: settings.compactMap { setting in
                setting.mutedUntil.map { (setting.channelId, $0) }
            })
        }

        await loadPins()

        if let privacy: PrivacySettings = try? await client.query("users.getPrivacy") {
            allowsDirectMessages = privacy.allowDirectMessages
        }

        if let presence: PresenceState = try? await client.query("users.getPresence") {
            ownPresence = presence.presence
            ownCustomStatus = presence.customStatus
            applyOwnPresence()
        }
    }

    func setPresence(_ presence: Presence, customStatus: String?) async throws {
        guard let client else {
            return
        }

        struct PresenceInput: Encodable {
            let presence: Presence
            let customStatus: String?
        }

        try await client.mutation("users.setPresence", input: PresenceInput(presence: presence, customStatus: customStatus))

        ownPresence = presence
        ownCustomStatus = customStatus?.isEmpty == true ? nil : customStatus
        applyOwnPresence()
    }

    // the own entry shows the status picked, invisible as offline the way others see it
    private func applyOwnPresence() {
        guard let ownUserId else {
            return
        }

        usersById[ownUserId]?.status = ownPresence.status
        usersById[ownUserId]?.customStatus = ownCustomStatus
    }

    // the server gets a ticket only the relay can open and a key of this device's to encrypt to,
    // never the device token itself. the ticket runs out after a while, so every launch asks
    // for a fresh one
    func registerPushDevice(_ token: String) async {
        CredentialStore.devicePushToken = token

        guard
            let client,
            let address,
            !CredentialStore.isPushMuted(for: address),
            let serverId = serverInfo?.serverId,
            let serverKey = serverInfo?.pushRelayKey,
            let relay = PushRelay.url,
            let encryptionKey = PushKeys.encryptionKey(for: serverId)
        else {
            return
        }

        struct DeviceInput: Encodable {
            let token: String
            let relayTicket: String
            let encryptionKey: String
        }

        // a debug build is signed for the apns sandbox, which only accepts its own tokens
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif

        do {
            let ticket = try await PushRelay.ticket(relay: relay, deviceToken: token, sandbox: sandbox, serverKey: serverKey)

            try await client.mutation(
                "notifications.registerDevice",
                input: DeviceInput(token: ticket.id, relayTicket: ticket.ticket, encryptionKey: encryptionKey)
            )
            pushToken = ticket.id
        } catch {
            showError(error)
        }
    }

    func deviceSessions() async throws -> [DeviceSession] {
        guard let client else {
            return []
        }

        return try await client.query("sessions.getAll")
    }

    func revokeSession(_ sessionId: String) async throws {
        guard let client else {
            return
        }

        try await client.mutation("sessions.revoke", input: ["sessionId": sessionId])
    }

    func revokeOtherSessions() async throws -> Int {
        guard let client else {
            return 0
        }

        struct NoInput: Encodable {}

        let result: RevokedSessions = try await client.mutation("sessions.revokeOthers", input: NoInput())

        return result.revokedCount
    }

    // the server signs every device out afterwards, this one included
    func changePassword(current: String, new: String) async throws {
        guard let client else {
            return
        }

        struct PasswordInput: Encodable {
            let currentPassword: String
            let newPassword: String
            let confirmNewPassword: String
        }

        try await client.mutation(
            "users.updatePassword",
            input: PasswordInput(currentPassword: current, newPassword: new, confirmNewPassword: new)
        )
    }

    // the server closes this account's sockets as it deletes it, so this device signs out after
    func deleteOwnAccount(password: String?, wipe: Bool) async throws {
        guard let client else {
            return
        }

        struct DeleteInput: Encodable {
            let password: String?
            let wipe: Bool
        }

        try await client.mutation("users.deleteOwn", input: DeleteInput(password: password, wipe: wipe))

        signOut(message: "Your account has been deleted.")
    }

    var isPushEnabled: Bool {
        guard let address else {
            return false
        }

        return serverInfo?.offersPush == true && !CredentialStore.isPushMuted(for: address)
    }

    func setPushEnabled(_ enabled: Bool) async {
        guard let address else {
            return
        }

        CredentialStore.setPushMuted(!enabled, for: address)

        if enabled {
            if let token = CredentialStore.devicePushToken {
                await registerPushDevice(token)
            } else {
                hasRequestedPush = false
                await enablePushIfAvailable()
            }
        } else if let client, let pushToken {
            try? await client.mutation("notifications.unregisterDevice", input: ["token": pushToken])
            self.pushToken = nil
        }
    }

    func updateProfile(name: String, bio: String, profileColor: String) async throws {
        guard let client else {
            return
        }

        struct ProfileInput: Encodable {
            let name: String
            let profileColor: String
            let bio: String
        }

        try await client.mutation("users.update", input: ProfileInput(name: name, profileColor: profileColor, bio: bio))
    }

    enum ProfileImage: String {
        case avatar = "users.changeAvatar"
        case banner = "users.changeBanner"
    }

    // uploads the picture and sets it, or with no file removes the one there is
    func changeProfileImage(_ kind: ProfileImage, fileAt fileURL: URL?) async throws {
        struct ImageInput: Encodable {
            let fileId: String?
        }

        guard let client, let address, let token else {
            return
        }

        var fileId: String?

        if let fileURL {
            fileId = try await UploadAPI.upload(fileAt: fileURL, name: fileURL.lastPathComponent, to: address, token: token, isProfileImage: true).id
        }

        try await client.mutation(kind.rawValue, input: ImageInput(fileId: fileId))
    }

    // once per sign in, a reconnect would only register the same token again
    func enablePushIfAvailable() async {
        guard !hasRequestedPush else {
            return
        }

        hasRequestedPush = true

        guard
            serverInfo?.offersPush == true,
            (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
        else {
            return
        }

        PlatformApplication.shared.registerForRemoteNotifications()
    }
}
