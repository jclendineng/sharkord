import SwiftUI

// others.getActivityLog, TActivityLogEntry
struct ActivityLogEntry: Decodable, Identifiable {
    // a param is a name, a flag or a count, and null when what it named was deleted since
    enum Param: Decodable {
        case text(String)
        case number(Double)
        case flag(Bool)
        case missing

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()

            if container.decodeNil() {
                self = .missing
            } else if let flag = try? container.decode(Bool.self) {
                self = .flag(flag)
            } else if let number = try? container.decode(Double.self) {
                self = .number(number)
            } else {
                self = .text(try container.decode(String.self))
            }
        }
    }

    let id: Int
    let type: String
    let createdAt: Int
    let userId: Int?
    let userName: String?
    let ip: String?
    let params: [String: Param]

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(createdAt) / 1000)
    }

    func text(_ key: String) -> String? {
        if case let .text(value) = params[key] {
            return value
        }

        return nil
    }

    // the same keys as the web client's activity-log/helpers.ts
    var wordingKey: String {
        guard Self.knownTypes.contains(type) else {
            return "unknown"
        }

        if Self.actorTypes.contains(type), text("by") == nil {
            return "\(type)_noActor"
        }

        if case .flag(false) = params["pinned"] {
            return "\(type)_off"
        }

        if case .flag(false) = params["enabled"] {
            return "\(type)_off"
        }

        return type
    }

    private static let actorTypes: Set<String> = ["USER_KICKED", "USER_BANNED", "USER_UNBANNED"]

    // packages/shared ActivityLogType, an entry from a newer server reads with the fallback
    private static let knownTypes: Set<String> = [
        "SERVER_STARTED", "EDIT_SERVER_SETTINGS", "ACTIVITY_LOG_CLEARED", "USER_CREATED", "USER_JOINED", "USER_LEFT", "USER_KICKED",
        "USER_BANNED", "USER_UNBANNED", "USER_DELETED", "USER_UPDATED_PASSWORD", "USER_CLAIMED_OWNERSHIP",
        "CREATED_ROLE", "DELETED_ROLE", "UPDATED_ROLE", "UPDATED_DEFAULT_ROLE", "REORDERED_ROLES",
        "CREATED_CHANNEL", "DELETED_CHANNEL", "UPDATED_CHANNEL", "REORDERED_CHANNELS",
        "UPDATED_CHANNEL_PERMISSIONS", "DELETED_CHANNEL_PERMISSIONS", "CREATED_INVITE", "DELETED_INVITE",
        "USED_INVITE", "CREATED_EMOJI", "DELETED_EMOJI", "UPDATED_EMOJI", "CREATED_STICKER", "DELETED_STICKER",
        "UPDATED_STICKER", "CREATED_SOUND", "DELETED_SOUND", "UPDATED_SOUND", "CREATED_CATEGORY",
        "DELETED_CATEGORY", "UPDATED_CATEGORY", "REORDERED_CATEGORIES", "EXECUTED_PLUGIN_COMMAND",
        "EXECUTED_PLUGIN_ACTION", "PLUGIN_TOGGLED", "PLUGIN_INSTALLED", "PLUGIN_UPDATED", "PLUGIN_REMOVED",
        "PLUGIN_SETTING_UPDATED", "PLUGIN_CAPABILITY_ACCESS_UPDATED", "PLUGIN_CAPABILITY_ACCESS_RESET",
        "TOGGLED_MESSAGE_PIN", "BLOCKED_UPLOAD"
    ]
}

private struct ActivityLogPage: Decodable {
    let entries: [ActivityLogEntry]
    let nextCursor: Int?
}

private struct EmptyInput: Encodable {}

private struct ActivityLogQuery: Encodable {
    let cursor: Int?
    let category: String?
    let userId: Int?
}

// packages/shared ACTIVITY_LOG_CATEGORIES
private enum ActivityLogCategory: String, CaseIterable, Identifiable {
    case server
    case members
    case roles
    case channels
    case invites
    case expressions
    case plugins
    case uploads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .server:
            String(localized: "Server")
        case .members:
            String(localized: "Members")
        case .roles:
            String(localized: "Roles")
        case .channels:
            String(localized: "Channels")
        case .invites:
            String(localized: "Invites")
        case .expressions:
            String(localized: "Emoji, Stickers and Sounds")
        case .plugins:
            String(localized: "Plugins")
        case .uploads:
            String(localized: "Blocked Uploads")
        }
    }
}

struct ActivityLogScreen: View {
    @Environment(SessionStore.self) private var session

    @State private var entries: [ActivityLogEntry] = []
    @State private var nextCursor: Int?
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var category: ActivityLogCategory?
    @State private var member: (id: Int, name: String)?
    @State private var isConfirmingClear = false
    // a page that lands after the filters changed again belongs to the old filters
    @State private var generation = 0

    var body: some View {
        Group {
            if isLoading && entries.isEmpty {
                ProgressView()
            } else if let errorMessage, entries.isEmpty {
                ContentUnavailableView("Couldn't load the activity log", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else {
                list
            }
        }
        .background(Theme.deepBackground)
        .navigationTitle("Activity Log")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                filterMenu
            }
        }
        .confirmationDialog("Clear the activity log?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("Clear Log", role: .destructive, action: clear)
        } message: {
            Text("Every entry is deleted for good. One entry saying you cleared it stays.")
        }
        .task(id: filterKey) {
            await reload()
        }
    }

    private var filterKey: String {
        "\(category?.rawValue ?? "")-\(member?.id ?? 0)"
    }

    private var list: some View {
        List {
            if let member {
                Section {
                    Button {
                        self.member = nil
                    } label: {
                        Label("Show Everyone", systemImage: "xmark.circle.fill")
                    }
                } header: {
                    Text("Only \(member.name)")
                }
            }

            if entries.isEmpty {
                Text("Nothing here yet.")
                    .foregroundStyle(.secondary)
            }

            ForEach(entries) { entry in
                ActivityLogRow(entry: entry)
                    .contextMenu {
                        if let userId = entry.userId {
                            let name = entry.userName ?? String(localized: "Unknown User")

                            Button {
                                member = (userId, name)
                            } label: {
                                Label("Show Only \(name)", systemImage: "person.crop.circle")
                            }
                        }
                    }
                    .onAppear {
                        if entry.id == entries.last?.id {
                            loadMore()
                        }
                    }
            }

            if isLoadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $category) {
                Text("All Except Joins").tag(ActivityLogCategory?.none)

                ForEach(ActivityLogCategory.allCases) { category in
                    Text(category.title).tag(ActivityLogCategory?.some(category))
                }
            }

            if session.can(.manageSettings) {
                Divider()

                Button(role: .destructive) {
                    isConfirmingClear = true
                } label: {
                    Label("Clear Log", systemImage: "trash")
                }
            }
        } label: {
            Label("Filter", systemImage: category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    private func fetch(cursor: Int?) async throws -> ActivityLogPage {
        try await session.request(
            "others.getActivityLog",
            ActivityLogQuery(cursor: cursor, category: category?.rawValue, userId: member?.id)
        )
    }

    private func reload() async {
        generation += 1

        let current = generation

        isLoading = true
        errorMessage = nil

        do {
            let page = try await fetch(cursor: nil)

            guard current == generation else {
                return
            }

            entries = page.entries
            nextCursor = page.nextCursor
        } catch {
            guard current == generation else {
                return
            }

            entries = []
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    private func clear() {
        Task {
            do {
                try await session.perform("others.clearActivityLog", EmptyInput())
                await reload()
            } catch {
                session.showError(error)
            }
        }
    }

    private func loadMore() {
        guard let cursor = nextCursor, !isLoadingMore else {
            return
        }

        let current = generation

        isLoadingMore = true

        Task {
            let page = try? await fetch(cursor: cursor)

            guard current == generation else {
                return
            }

            if let page {
                entries += page.entries
                nextCursor = page.nextCursor
            }

            isLoadingMore = false
        }
    }
}

private struct ActivityLogRow: View {
    let entry: ActivityLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(sentence)

            if let reason = entry.text("reason") {
                Text("Reason: \(reason)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let fields = entry.text("fields") {
                Text("Changed: \(fields)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let signature = entry.text("signature") {
                Text(signature)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 6) {
                Text(entry.date, format: .relative(presentation: .named))

                if let ip = entry.ip {
                    Text(ip)
                        .monospaced()
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // the catalog holds one template per wording key, the same text as the web client's with the
    // names put in by hand, since their order differs between languages
    private var sentence: String {
        // a plain string, so the catalog looks up this key and not an "activity.%@" template
        let key = "activity." + entry.wordingKey
        var text = String(localized: String.LocalizationValue(key))
        var values = [
            "user": entry.userName ?? String(localized: "Unknown User"),
            "type": entry.type
        ]

        for (key, param) in entry.params {
            switch param {
            case let .text(value):
                values[key] = value
            case let .number(value):
                values[key] = value.formatted()
            case .flag:
                break
            case .missing:
                values[key] = String(localized: "(deleted)")
            }
        }

        for (key, value) in values {
            text = text.replacingOccurrences(of: "{{\(key)}}", with: value)
        }

        return text
    }
}
