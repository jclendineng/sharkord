import SwiftUI

struct RootView: View {
    @Environment(ServerListStore.self) private var servers

    var body: some View {
        Group {
            #if DEBUG
            if DebugLaunch.opensVoicePlayground {
                VoicePlayground()
            } else {
                app
            }
            #else
            app
            #endif
        }
        .tint(Theme.blurple)
        .appAppearance()
        .sheet(item: pendingShare) { share in
            ShareToSheet(share: share)
                .environment(servers)
                .appSheet()
        }
    }

    private var pendingShare: Binding<PendingShare?> {
        @Bindable var servers = servers

        return $servers.pendingShare
    }

    @ViewBuilder
    private var app: some View {
        if let session = servers.signingInSession {
            // a new sign in, such as an invite link opened while the welcome screen showed, starts
            // the screen over so it picks up the link instead of keeping the old screen's state
            ConnectView(canCancel: !servers.sessions.isEmpty)
                .environment(session)
                // the sign in screens are drawn over a night sky in either appearance
                .alwaysDark()
                .id(ObjectIdentifier(session))
        } else if let session = servers.selectedSession {
            HomeView(session: session)
                .modifier(RecoveryCodeAlert(session: session))
        }
    }
}

#if DEBUG
// see DebugLaunch.opensVoicePlayground
private struct VoicePlayground: View {
    @Environment(ServerListStore.self) private var servers

    @State private var session = SessionStore(address: nil)
    @State private var isPresented = false

    private let channel = Channel(id: 1, type: .voice, name: "General Voice", topic: nil, private: false, isDm: false, position: 0, categoryId: nil)

    var body: some View {
        ZStack {
            Theme.deepBackground.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                ForEach(0..<8) { index in
                    Text("Channel \(index)")
                        .foregroundStyle(Theme.text)
                }

                Button("Open Voice Channel", action: open)
            }
            .padding(40)
        }
        .sheet(isPresented: $isPresented) {
            VoiceChannelSheet(channel: channel)
                .environment(session)
                .environment(servers)
                .appSheet()
        }
        .environment(session)
    }

    private func open() {
        isPresented = true
    }
}
#endif

// upstream's server gives a new account a code that resets its password, once
private struct RecoveryCodeAlert: ViewModifier {
    let session: SessionStore

    func body(content: Content) -> some View {
        content
            .alert("Save your recovery code", isPresented: isPresented, presenting: session.recoveryCode) { code in
                Button("Copy") {
                    Platform.copy(code)
                }

                Button("I've saved it", role: .cancel) {}
            } message: { code in
                Text("\(code)\n\nIf you forget your password, this code lets you set a new one. It is only shown once, so keep it somewhere safe.")
            }
    }

    private var isPresented: Binding<Bool> {
        Binding(
            get: { session.recoveryCode != nil },
            set: { isShown in
                if !isShown {
                    session.recoveryCode = nil
                }
            }
        )
    }
}
