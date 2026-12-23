import Foundation
import Testing
@testable import Sharkord

// where upstream's server differs from this fork's, and what broke on it
@MainActor
struct UpstreamTests {
    private static let address = ServerAddress(userInput: "https://example.com/chat")!

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func moderator(features: String) throws -> SessionStore {
        let session = SessionStore(address: Self.address)

        session.serverInfo = try decode(ServerInfo.self, #"{"serverId":"s","version":"0.0.35","name":"n","description":null,"logo":null,"allowNewUsers":true\#(features)}"#)
        session.rolesById = [2: try decode(Role.self, ##"{"id":2,"name":"Moderator","color":"#ffffff","isDefault":false,"isPersistent":false,"permissions":["MANAGE_USERS","PIN_MESSAGES"]}"##)]
        session.usersById = [5: try decode(PublicUser.self, #"{"id":5,"name":"mod","profileColor":"blue","bannerColor":null,"bio":null,"banned":false,"roleIds":[2],"createdAt":1}"#)]
        session.ownUserId = 5

        return session
    }

    @Test func pluginConversationDecodesAndGoesByItsPlugin() throws {
        let session = SessionStore(address: Self.address)

        session.directMessages = [try decode(DirectMessageConversation.self, #"{"channelId":25,"userId":null,"pluginId":"some-plugin","lastMessageAt":1,"closedAt":null}"#)]

        #expect(session.conversationTitle(for: 25) == "some-plugin")
    }

    @Test func manageUsersCoversModerationOnlyOnUpstream() throws {
        let upstream = try moderator(features: "")
        let fork = try moderator(features: #","features":[]"#)

        #expect(upstream.can(.kickMembers))
        #expect(upstream.can(.pinDmMessages))
        #expect(!upstream.can(.manageRoles))
        #expect(!fork.can(.kickMembers))
    }

    @Test(arguments: ["TIMEOUT", "TOO_MANY_REQUESTS", "INTERNAL_SERVER_ERROR"])
    func aBusyServerIsNotARefusal(code: String) {
        #expect(!TRPCError(message: "", code: code).refusesSignIn)
        #expect(TRPCError(message: "", code: "UNAUTHORIZED").refusesSignIn)
    }

    @Test func pluginSettingListsSurviveTheRoundTrip() throws {
        let json = #"{"channels":[3,4],"modes":["fast"],"none":[]}"#
        let values = try decode([String: PluginSettingValue].self, json)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys

        #expect(String(decoding: try encoder.encode(values), as: UTF8.self) == json)
    }

    @Test func customEmojiSurvivesAnEdit() throws {
        let emoji = try decode(CustomEmoji.self, #"{"id":1,"name":"party-parrot","file":{"id":1,"name":"a.png","originalName":"a.png","size":1,"mimeType":"image/png"}}"#)
        let sent = ChannelMessagesStore.customEmojiSpans(in: "<p>hi :party-parrot: :other:</p>", emojis: [emoji], address: Self.address)

        #expect(sent == #"<p>hi <span data-name="party-parrot" data-type="emoji" class="emoji-image"><img src="/public/a.png" alt="party-parrot emoji" draggable="false"></span> :other:</p>"#)
        #expect(HTMLText.markdown(from: sent) == "hi :party-parrot: :other:")
        #expect(HTMLText.markdown(from: #"<p><span data-name="smile" data-type="emoji">😄</span></p>"#) == "😄")
    }

    @Test func anotherServersEmojiIsNotOffered() throws {
        let session = SessionStore(address: nil)

        session.customEmojis = [try decode(CustomEmoji.self, #"{"id":1,"name":"party-parrot","file":{"id":1,"name":"a.png","originalName":"a.png","size":1,"mimeType":"image/png"}}"#)]

        #expect(["party-parrot", "elsewhere", "heart"].filter(session.hasEmoji) == ["party-parrot", "heart"])
    }
}
