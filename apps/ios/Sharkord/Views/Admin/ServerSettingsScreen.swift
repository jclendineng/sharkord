import SwiftUI

// everything the web client's server settings do, so nobody has to leave the app. each
// section shows only to someone who may use it, the server checks again on every change.
// a list of pages on a phone, discord's whole window with the pages down the side on a mac
struct ServerSettingsScreen: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var selection: ServerSettingsPage?

    private var sections: [(title: String?, pages: [ServerSettingsPage])] {
        ServerSettingsPage.sections.compactMap { section in
            let pages = section.pages.filter { $0.isAllowed(in: session) }

            // the first group under the server's own name, as discord's, so every group has one
            return pages.isEmpty ? nil : (section.title ?? session.serverName, pages)
        }
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    // an ipad's page is as wide as a mac's sheet, so it gets the pages down the side too
    var body: some View {
        if Platform.isMac {
            splitView
        } else if Platform.isPad && horizontalSizeClass == .regular {
            splitView
                .presentationSizing(.page)
        } else {
            stackView
        }
    }

    private var stackView: some View {
        NavigationStack {
            SettingsForm {
                ForEach(sections, id: \.pages) { section in
                    Section {
                        ForEach(section.pages, id: \.self) { page in
                            NavigationLink {
                                page.screen
                            } label: {
                                SettingsRow(title: page.title, systemImage: page.systemImage)
                            }
                        }
                    } header: {
                        if let title = section.title {
                            Text(title)
                        }
                    }
                }
            }
            .settingsListStyle()
            .navigationTitle("Server Settings")
            .inlineNavigationTitle()
            #if !os(macOS)
            .toolbar {
                CloseToolbarItem(action: close)
            }
            #endif
        }
        // a page on ipad, the same size user settings opens at, rather than a narrow card
        .presentationSizing(.page)
        .presentationBackground(Theme.deepBackground)
    }

    private var splitView: some View {
        SettingsWindow {
            // discord's settings sidebar: plain rows with a soft rounded highlight, no cards or
            // lines between them
            List {
                ForEach(sections, id: \.pages) { section in
                    Section {
                        if let title = section.title {
                            SettingsSidebarHeader(title: title)
                        }

                        ForEach(section.pages, id: \.self) { page in
                            SettingsSidebarRow(title: page.title, systemImage: page.systemImage, isSelected: selection == page) {
                                selection = page
                            }
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
            }
            .settingsSidebarStyle()
            // its first rows have no title or search above them, and sat against the sheet's edge
            .safeAreaPadding(.top, 10)
        } detail: {
            // a stack of its own per page, so a page's own links push inside it and picking
            // another page starts over
            NavigationStack {
                if let selection {
                    selection.screen
                        .settingsPage(onClose: close)
                }
            }
            .id(selection)
        }
        .onAppear(perform: selectFirstPage)
    }

    private func selectFirstPage() {
        if selection == nil {
            selection = sections.first?.pages.first
        }
    }

    private func close() {
        dismiss()
    }
}

enum ServerSettingsPage: Hashable {
    case overview
    case roles
    case emoji
    case stickers
    case soundboard
    case members
    case invites
    case channels
    case storage
    case activityLog
    case plugins

    static let sections: [(title: String?, pages: [ServerSettingsPage])] = [
        (nil, [.overview, .roles, .emoji, .stickers, .soundboard]),
        (String(localized: "Community"), [.members, .invites, .channels]),
        (String(localized: "Server"), [.storage, .activityLog, .plugins])
    ]

    var title: String {
        switch self {
        case .overview:
            String(localized: "Overview")
        case .roles:
            String(localized: "Roles")
        case .emoji:
            String(localized: "Emoji")
        case .stickers:
            String(localized: "Stickers")
        case .soundboard:
            String(localized: "Soundboard")
        case .members:
            String(localized: "Members")
        case .invites:
            String(localized: "Invites")
        case .channels:
            String(localized: "Channels")
        case .storage:
            String(localized: "Storage")
        case .activityLog:
            String(localized: "Activity Log")
        case .plugins:
            String(localized: "Plugins")
        }
    }

    var systemImage: String {
        switch self {
        case .overview:
            "info.circle.fill"
        case .roles:
            "shield.lefthalf.filled"
        case .emoji:
            "face.smiling.inverse"
        case .stickers:
            "seal.fill"
        case .soundboard:
            "waveform"
        case .members:
            "person.2.fill"
        case .invites:
            "link"
        case .channels:
            "number"
        case .storage:
            "internaldrive.fill"
        case .activityLog:
            "list.bullet.rectangle.fill"
        case .plugins:
            "puzzlepiece.extension.fill"
        }
    }

    func isAllowed(in session: SessionStore) -> Bool {
        switch self {
        case .overview:
            session.can(.manageSettings)
        case .roles:
            session.can(.manageRoles)
        case .emoji:
            session.can(.manageEmojis)
        case .stickers:
            session.supports(.stickers) && session.can(.manageEmojis)
        case .soundboard:
            session.supports(.soundboard) && session.can(.manageSoundboard)
        case .members:
            Permission.userModeration.contains(where: session.can)
        case .invites:
            session.can(.manageInvites)
        case .channels:
            session.can(.manageChannels) || session.can(.manageCategories) || session.can(.manageChannelPermissions)
        case .storage:
            session.can(.manageStorage)
        case .activityLog:
            session.supports(.activityLog) && session.can(.viewActivityLog)
        case .plugins:
            session.can(.managePlugins)
        }
    }

    @ViewBuilder
    var screen: some View {
        switch self {
        case .overview:
            GeneralSettingsScreen()
        case .roles:
            RolesScreen()
        case .emoji:
            EmojiManagerList()
        case .stickers:
            StickersScreen()
        case .soundboard:
            SoundboardScreen()
        case .members:
            MembersScreen()
        case .invites:
            InvitesScreen()
        case .channels:
            ChannelsAdminScreen()
        case .storage:
            StorageSettingsScreen()
        case .activityLog:
            ActivityLogScreen()
        case .plugins:
            PluginsScreen()
        }
    }
}
