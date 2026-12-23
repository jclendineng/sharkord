import Foundation

struct ServerInfo: Decodable {
    let serverId: String
    let name: String
    let description: String?
    let allowNewUsers: Bool
    let logo: SharkordFile?
    // optional so servers from before oidc still decode
    let oidcEnabled: Bool?
    let oidcDisableLocalLogin: Bool?
    // the key the server signs relay pushes with, nil when its admins turned push off or it is
    // from before the relay
    let pushRelayKey: String?
    // where reports about the server or a message on it go, set by its admins
    let reportEmail: String?
    // what the fork's server adds over upstream sharkord. upstream sends none
    let features: Set<String>?

    func supports(_ feature: ServerFeature) -> Bool {
        features?.contains(feature.rawValue) == true
    }

    // upstream's server ends an sso sign in on its own web page and never hands it back to the
    // app, so only a server that lists features can sign the app in through sso
    var offersAppSSO: Bool {
        oidcEnabled == true && features != nil
    }

    // through the relay, the only way a server reaches the app
    var offersPush: Bool {
        pushRelayKey != nil && PushRelay.url != nil
    }
}

// ServerFeature in packages/shared, one for each thing this fork's server adds. a server without
// one, upstream's or this fork's from before the list, gets none of it shown
enum ServerFeature: String {
    case polls
    case gifs
    case stickers
    case soundboard
    case twoFactor = "two-factor"
    case deviceSessions = "device-sessions"
    case deviceSignIn = "device-sign-in"
    case groupDMs = "group-dms"
    case friends
    case presence
    case notes
    case markUnread = "mark-unread"
    case mentions
    case threadsList = "threads-list"
    case channelNotifications = "channel-notifications"
    case privacy
    case passwordReset = "password-reset"
    case roleOrder = "role-order"
    case onboarding
    case ipBans = "ip-bans"
    case searchFilters = "search-filters"
    case pinnedChannels = "pinned-channels"
    case fileSigning = "file-signing"
    case blocking
    case reports
    case dataExport = "data-export"
    case activityLog = "activity-log"
}

struct Handshake: Decodable {
    let handshakeHash: String
    let hasPassword: Bool
}

struct JoinResult: Decodable {
    let categories: [ChannelCategory]
    let channels: [Channel]
    let users: [PublicUser]
    let serverId: String
    let serverName: String
    let ownUserId: Int
    // missing on a server from before the about page asked for it
    let serverVersion: String?
    // false for an account made through sso, which has no password to confirm with
    let ownUserPasswordSet: Bool?
    let roles: [Role]
    let emojis: [CustomEmoji]
    let stickers: [Sticker]?
    // missing on a server from before the soundboard
    let sounds: [SoundboardSound]?
    let publicSettings: PublicSettings
    // this account's resolved permissions in each channel, keyed by channel id
    let channelPermissions: [String: ChannelPermissions]?
    // keyed by channel id, sent as strings since it is a JSON object
    let readStates: [String: Int]
    let voiceMap: [String: VoiceChannelUsers]
    // from upstream 0.0.29 on, which dropped dms.get, and this fork's server since matching it.
    // missing from an older server
    let directMessages: [DirectMessageConversation]?
}

// one channel's entry in the join payload and in channels.onPermissionsUpdate
struct ChannelPermissions: Decodable {
    let channelId: Int
    let permissions: [String: Bool]
}

struct ReadStateUpdate: Decodable {
    let channelId: Int
    let count: Int
}

struct ReadStateDelta: Decodable {
    let channelId: Int
    let delta: Int
}

struct PublicSettings: Decodable {
    let storageUploadEnabled: Bool
    let directMessagesEnabled: Bool
    let storageUploadMaxFileSize: Int
    let storageFileSharingInDirectMessages: Bool
    let storageMaxFilesPerMessage: Int
    // missing on a server from before gifs
    let gifsEnabled: Bool?
    // missing on a server from before freesound search
    let soundSearchEnabled: Bool?
    // the rules message members react to for access, missing from an older server
    let onboardingMessageId: Int?
    // whether cameras send several qualities for viewers to pick from, missing from an older server
    let webRtcSimulcastEnabled: Bool?
}

struct Role: Decodable, Hashable, Identifiable {
    let id: Int
    let name: String
    let color: String
    // optional so a role from an event without them still decodes
    let permissions: [String]?
    // missing on a server from before roles had an order
    let position: Int?
    let isDefault: Bool?

    // discord's order: the owner's role first, the default one last, the rest as arranged
    static func ranksAbove(_ lhs: Role, _ rhs: Role) -> Bool {
        let lhsKey = (lhs.isDefault == true ? 1 : 0, lhs.id == 1 ? 0 : 1, lhs.position ?? lhs.id, lhs.id)
        let rhsKey = (rhs.isDefault == true ? 1 : 0, rhs.id == 1 ? 0 : 1, rhs.position ?? rhs.id, rhs.id)

        return lhsKey < rhsKey
    }
}

struct CustomEmoji: Decodable, Hashable, Identifiable {
    let id: Int
    let name: String
    let file: SharkordFile
}

struct DirectMessageConversation: Decodable, Hashable, Identifiable {
    let channelId: Int
    // nil when upstream's server says a plugin is on the other side
    let userId: Int?
    var pluginId: String?
    var lastMessageAt: Int
    // the newest message as plain text and who sent it, missing from an older server
    var lastMessagePreview: String?
    var lastMessageUserId: Int?
    // a group conversation, missing for two people and from an older server
    var group: GroupInfo?
    // when you closed it, sent in the join's list, which has closed ones too. dms.get leaves them out
    var closedAt: Int?

    var id: Int { channelId }

    // a closed conversation comes back with the first message after it was closed
    var isOpen: Bool {
        closedAt.map { lastMessageAt > $0 } ?? true
    }
}

struct GroupInfo: Decodable, Hashable {
    let name: String?
    // everyone in it but you
    let memberIds: [Int]
}

// discord's bounds for a group, packages/shared statics/dms.ts
enum GroupLimits {
    static let maxMembers = 10
    static let maxNameLength = 100
}

// friends.get: user ids
struct FriendLists: Decodable, Equatable {
    var friends: [Int] = []
    // asked by them, waiting on you
    var incoming: [Int] = []
    // asked by you, waiting on them
    var outgoing: [Int] = []
    // blocked by you, none from a server without blocking
    var blocked: [Int] = []

    private enum CodingKeys: String, CodingKey {
        case friends, incoming, outgoing, blocked
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        friends = try container.decode([Int].self, forKey: .friends)
        incoming = try container.decode([Int].self, forKey: .incoming)
        outgoing = try container.decode([Int].self, forKey: .outgoing)
        blocked = try container.decodeIfPresent([Int].self, forKey: .blocked) ?? []
    }
}

struct FriendshipUpdate: Decodable {
    let userId: Int
}

// where someone stands with you, for their profile's friend button
enum FriendStatus {
    case none
    case friends
    case incoming
    case outgoing
}

struct OpenedDirectMessage: Decodable {
    let channelId: Int
}

// sessions.getAll, one signed in device
struct DeviceSession: Decodable, Identifiable, Hashable {
    let id: String
    let os: String?
    let device: String?
    let ip: String?
    let city: String?
    let region: String?
    let country: String?
    let createdAt: Int
    let lastActiveAt: Int
    let isCurrent: Bool

    var lastActiveDate: Date {
        Date(timeIntervalSince1970: TimeInterval(lastActiveAt) / 1000)
    }
}

struct RefreshedToken: Decodable {
    let token: String
}

struct RevokedSessions: Decodable {
    let revokedCount: Int
}
