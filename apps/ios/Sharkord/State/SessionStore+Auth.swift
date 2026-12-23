import AuthenticationServices
import Foundation

// signing in every way the server allows, signing out and coming back to the app
extension SessionStore {
    func restoreSession() async {
        guard let address, let token = CredentialStore.token(for: address) else {
            return
        }

        // still connecting, but with the channels from last time on screen meanwhile
        if channels.isEmpty, let snapshot = JoinSnapshot.load(for: address) {
            apply(snapshot)
            serverInfo = JoinSnapshot.loadInfo(for: address)
        }

        await connect(address, token: token)
    }

    func signIn(serverURL: String, identity: String, password: String, invite: String? = nil, totp: String? = nil) async {
        guard let address = ServerAddress(userInput: serverURL) else {
            errorMessage = String(localized: "Enter a valid server address.")
            return
        }

        await signIn(address) {
            let login = try await AuthAPI.login(address, identity: identity, password: password, invite: invite, totp: totp)

            recoveryCode = login.recoveryCode

            return login.token
        }
    }

    // a qr code from a device already signed in, approved there rather than typed in here
    func signIn(serverURL: String, linkToken: String) async {
        guard let address = ServerAddress(userInput: serverURL) else {
            errorMessage = String(localized: "That code doesn't hold a server address.")
            return
        }

        await signIn(address) {
            try await AuthAPI.waitForLinkApproval(address, token: linkToken)
        }
    }

    // a qr code this device shows, approved on one already signed in
    func signIn(address: ServerAddress, loginRequest: AuthAPI.LoginRequest) async {
        await signIn(address) {
            try await AuthAPI.waitForLoginRequestApproval(address, request: loginRequest)
        }
    }

    // authenticate shows the provider in a browser sheet and returns the url it redirected
    // back to, it lives in the view since that is where SwiftUI hands out the session
    func signInWithOIDC(serverURL: String, invite: String?, authenticate: (URL) async throws -> URL) async {
        guard let address = ServerAddress(userInput: serverURL) else {
            errorMessage = String(localized: "Enter a valid server address.")
            return
        }

        let login = OIDCLogin(address: address, invite: invite)

        await signIn(address) {
            let callbackURL = try await authenticate(login.startURL)
            let code = try login.handoffCode(from: callbackURL)

            return try await AuthAPI.exchangeOIDC(login, code: code)
        }
    }

    private func signIn(_ address: ServerAddress, token fetchToken: () async throws -> String) async {
        guard !address.isInsecure else {
            errorMessage = ServerAddress.insecureMessage
            return
        }

        errorMessage = nil
        phase = .connecting

        do {
            let token = try await fetchToken()

            self.address = address
            // first, since adopting this session signs out any older one for the same server,
            // which deletes that server's token from the keychain
            onAuthenticated?(self)
            CredentialStore.save(token: token, for: address)

            await connect(address, token: token)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            phase = .signedOut
        } catch is CancellationError {
            // left the screen that was waiting, there is nothing to report
            phase = .signedOut
        } catch let error as URLError where error.code == .cancelled {
            phase = .signedOut
        } catch let error as AuthAPI.RequestError where error.field == "totp" {
            // the password was right, the account wants its authenticator code next
            phase = .signedOut
            needsTwoFactorCode = true
            errorMessage = error.message == Self.twoFactorRequiredMessage ? nil : error.message
        } catch {
            phase = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    func submitServerPassword(_ password: String) async {
        guard case .needsServerPassword(let handshakeHash) = phase, let client else {
            return
        }

        errorMessage = nil

        do {
            try await join(handshakeHash: handshakeHash, password: password, on: client)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut(message: String? = nil) {
        reconnectTask?.cancel()
        stopVoice()

        // the socket has to stay open long enough to tell the server to stop pushing here
        if let client, let pushToken {
            Task {
                try? await client.mutation("notifications.unregisterDevice", input: ["token": pushToken])
                client.close()
            }
        } else {
            client?.close()
        }

        if let address {
            CredentialStore.deleteToken(for: address)
            JoinSnapshot.delete(for: address)
        }

        // the next sign in makes a new one, so nothing the server held opens again
        if let serverId = serverInfo?.serverId {
            PushKeys.delete(for: serverId)
        }

        if let address {
            FileTokens.shared.setClient(nil, for: address.baseURL.host() ?? "")
        }

        client = nil
        token = nil
        pushToken = nil
        friendLists = FriendLists()
        hasRequestedPush = false
        requestedChannelId = nil
        voiceUsers = [:]
        categories = []
        channels = []
        usersById = [:]
        unreadCounts = [:]
        messageStores = [:]
        threadStores = [:]
        directMessages = []
        closedDirectMessages = [:]
        rolesById = [:]
        customEmojis = []
        stickers = []
        sounds = []
        settings = nil
        errorMessage = message
        wantsSignInPrompt = message != nil
        hideReconnectingBanner()
        phase = .signedOut
    }

    // ios suspends the socket in the background, so coming back is the moment to retry without waiting
    func appDidBecomeActive() {
        // what arrived in the open chat while the app was behind others is read now
        for (channelId, store) in messageStores where store.isVisible {
            Task { await markAsRead(channelId) }
        }

        guard phase.isReconnecting, let address, let token else {
            return
        }

        reconnectTask?.cancel()
        reconnectTask = Task {
            await connect(address, token: token)
        }
    }
}
