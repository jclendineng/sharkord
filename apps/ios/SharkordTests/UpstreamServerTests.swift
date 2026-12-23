import Foundation
import Testing
@testable import Sharkord

// the app's own code against a real upstream server, which scripts/test-upstream.sh starts on
// empty data. skipped without one. calls and what only shows on screen are not covered
@MainActor
@Suite(.serialized, .enabled(if: UpstreamServer.isRunning))
struct UpstreamServerTests {
    private struct UserInput: Encodable { let userId: Int }
    private struct KickInput: Encodable { let userId: Int; let reason: String }

    @Test func joinsAsAnUpstreamServer() async throws {
        let owner = try await UpstreamServer.shared.owner()

        #expect(owner.phase == .connected)
        #expect(owner.isUpstreamServer)
        #expect(owner.isOwner)
        #expect(!owner.channels.isEmpty)

        if UpstreamServer.hasPluginChat {
            #expect(owner.directMessages.contains { $0.pluginId == "test-plugin" })
        }
    }

    @Test func sendsEditsAndPins() async throws {
        let owner = try await UpstreamServer.shared.owner()
        let channel = try #require(owner.channels.first { $0.type == .text && !$0.isDm })
        let store = owner.messages(for: channel.id)

        try await owner.addEmojis([(fileURL: try UpstreamServer.picture(), name: "test-party")])
        try await UpstreamServer.eventually { owner.customEmoji(named: "test-party") != nil }

        try await store.send("hi :test-party:", files: [])

        func newest() async throws -> Message {
            let page: MessagesPage = try await owner.request("messages.get", ["channelId": channel.id])

            return try #require(page.messages.max { $0.id < $1.id })
        }

        let sent = try await newest()
        let sentContent = try #require(sent.content)

        // the web draws a custom emoji from its picture alone
        #expect(sentContent.contains("<img src=\"/public/"))

        try await store.edit(sent, to: HTMLText.markdown(from: sentContent) + " edited", mentions: [])

        let edited = try await newest()

        #expect(edited.content?.contains("<img src=\"/public/") == true)
        #expect(edited.content?.contains("edited") == true)

        func isPinned() async throws -> Bool {
            let pinned: [Message] = try await owner.request("messages.getPinned", ["channelId": channel.id])

            return pinned.contains { $0.id == sent.id }
        }

        try await owner.setPinned(true, messageId: sent.id)
        #expect(try await isPinned())

        try await owner.setPinned(false, messageId: sent.id)
        #expect(try await !isPinned())
    }

    @Test func savesARoleWithEveryPermissionOffered() async throws {
        let owner = try await UpstreamServer.shared.owner()
        let offered = Permission.allCases.filter(\.existsUpstream).map(\.rawValue)

        try await UpstreamServer.shared.addRole(named: "Everything", permissions: offered, as: owner)

        let roles: [AdminRole] = try await owner.request("roles.getAll")
        let saved = try #require(roles.first { $0.name == "Everything" })

        #expect(Set(saved.permissions.map(\.rawValue)) == Set(offered))
    }

    @Test func aModeratorKicksWithAReason() async throws {
        let owner = try await UpstreamServer.shared.owner()
        let moderator = try await UpstreamServer.shared.member("moderator")
        let target = try await UpstreamServer.shared.member("target")
        let roleId = try await UpstreamServer.shared.addRole(named: "Moderator", permissions: ["MANAGE_USERS"], as: owner)
        let moderatorId = try #require(moderator.ownUserId)

        try await owner.perform("users.addRole", ["userId": moderatorId, "roleId": roleId])
        try await UpstreamServer.eventually { moderator.can(.kickMembers) }

        try await moderator.perform("users.kick", KickInput(userId: try #require(target.ownUserId), reason: "test reason"))
        try await UpstreamServer.eventually { target.phase == .signedOut }

        #expect(target.errorMessage?.contains("test reason") == true)
    }

    @Test func aRefusedTokenSignsOut() async throws {
        let address = try #require(UpstreamServer.address)
        let session = SessionStore(address: address)

        await session.connect(address, token: "nonsense")
        try await UpstreamServer.eventually { session.phase == .signedOut }
    }

    @Test func theAdminScreensLoad() async throws {
        struct Plugins: Decodable { let plugins: [AdminPlugin] }

        let owner = try await UpstreamServer.shared.owner()
        let ownerId = try #require(owner.ownUserId)

        let _: AdminServerSettings = try await owner.request("others.getSettings")
        let _: AdminStorage = try await owner.request("others.getStorageSettings")
        let _: [AdminInvite] = try await owner.request("invites.getAll")
        let _: Plugins = try await owner.request("plugins.get")
        let _: AdminUserInfo = try await owner.request("users.getInfo", UserInput(userId: ownerId))
        let users: [AdminUser] = try await owner.request("users.getAll")

        #expect(users.contains { $0.id == ownerId })
    }

    @Test func changesAProfilePictureWithoutUploadingFiles() async throws {
        let owner = try await UpstreamServer.shared.owner()
        let defaultRole = try #require(owner.rolesById.values.first { $0.isDefault == true })

        try await UpstreamServer.shared.save(roleId: defaultRole.id, name: defaultRole.name, permissions: ["SEND_MESSAGES", "SET_PROFILE_IMAGE"], as: owner)

        let member = try await UpstreamServer.shared.member("pictured")
        let memberId = try #require(member.ownUserId)

        try await member.changeProfileImage(.avatar, fileAt: UpstreamServer.picture())
        try await UpstreamServer.eventually { member.usersById[memberId]?.avatar != nil }
    }
}

@MainActor
final class UpstreamServer {
    static let shared = UpstreamServer()

    // set by scripts/test-upstream.sh, xcodebuild hands TEST_RUNNER_ variables on without the prefix
    nonisolated private static let environment = ProcessInfo.processInfo.environment
    nonisolated static let isRunning = environment["SHARKORD_UPSTREAM_SERVER"] != nil
    static let address = environment["SHARKORD_UPSTREAM_SERVER"].flatMap { ServerAddress(userInput: $0) }
    nonisolated static let hasPluginChat = environment["SHARKORD_UPSTREAM_PLUGIN_CHAT"] == "1"

    private struct TimedOut: Error {}

    private var ownerSession: SessionStore?

    private init() {}

    // the first account, which the script gives the plugin's conversation to
    func owner() async throws -> SessionStore {
        if let ownerSession {
            return ownerSession
        }

        let session = try await member("owner")

        try await session.perform("others.useSecretToken", ["token": Self.environment["SHARKORD_UPSTREAM_TOKEN"] ?? ""])
        try await Self.eventually { session.isOwner }

        ownerSession = session

        return session
    }

    func member(_ identity: String) async throws -> SessionStore {
        let address = try #require(Self.address)
        let login = try await AuthAPI.login(address, identity: identity, password: "password123")
        let session = SessionStore(address: address)

        await session.connect(address, token: login.token)
        try await Self.eventually { session.phase == .connected && session.serverInfo != nil }

        return session
    }

    @discardableResult
    func addRole(named name: String, permissions: [String], as owner: SessionStore) async throws -> Int {
        struct NoInput: Encodable {}

        let roleId: Int = try await owner.perform("roles.add", NoInput())

        try await save(roleId: roleId, name: name, permissions: permissions, as: owner)

        return roleId
    }

    func save(roleId: Int, name: String, permissions: [String], as owner: SessionStore) async throws {
        struct RoleInput: Encodable {
            let roleId: Int
            let name: String
            let color: String
            let permissions: [String]
            let storageQuotaOverrideEnabled: Bool
            let storageSpaceQuota: Int
        }

        let input = RoleInput(roleId: roleId, name: name, color: "#ffffff", permissions: permissions, storageQuotaOverrideEnabled: false, storageSpaceQuota: 0)

        try await owner.perform("roles.update", input)
    }

    static func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() {
                return
            }

            try await Task.sleep(for: .milliseconds(50))
        }

        throw TimedOut()
    }

    static func picture() throws -> URL {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let url = FileManager.default.temporaryDirectory.appending(path: "picture.png")

        try #require(Data(base64Encoded: png)).write(to: url)

        return url
    }
}
