import SwiftUI

@main
struct SharkordApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #else
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #endif
    @State private var servers = ServerListStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                // the mac's right click menus, drawn over everything else in the window
                .overlay {
                    PointerMenuLayer()
                }
                .phoneControlStyle()
                .windowTitleBlank()
                .macWindowMinimumSize()
                .guardsLeavingLinks(servers: servers)
                .environment(servers)
                .task {
                    KeyboardMetrics.start()
                    AudioInputPreference.start()
                    PushToTalk.start(servers: servers)
                    #if os(iOS)
                    CallActivity.start(servers: servers)
                    #endif
                    appDelegate.servers = servers
                    await servers.restore()
                    servers.takePendingShare()
                }
                // sharkord:// links, invites and sign in codes alike, which work with any server
                // since nothing ties the app to one domain
                .onOpenURL { url in
                    servers.open(inviteURL: url)
                }
                // a mac opens a second window for every link otherwise, a share among them
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                // a session learns its server's id from the last join on disk or the live one,
                // and a tapped notification for that server can open then
                .onChange(of: servers.sessions.map(\.serverId)) {
                    servers.openPendingNotification()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        servers.appDidBecomeActive()
                    case .background:
                        servers.appDidEnterBackground()
                    default:
                        break
                    }
                }
        }
        // a mac opens a new window at its content's smallest otherwise
        .defaultSize(width: 1280, height: 820)
        .commands {
            AppCommands(servers: servers)
        }

        #if os(macOS)
        // the App menu's Settings… opens a window of its own, as a mac app's settings do
        Settings {
            SettingsScene()
                .environment(servers)
        }
        #endif
    }
}
