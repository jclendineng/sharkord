import Foundation
#if os(iOS)
import ActivityKit
#endif

// what the dynamic island and the lock screen show of a call, written by the app and drawn by
// SharkordWidgets
nonisolated struct CallActivityState: Codable, Hashable, Sendable {
    enum Status: String, Codable {
        case connecting
        case connected
        case muted
        case deafened
        // ios keeps the mic from the call until the app is opened, see MixingAudioDevice.listenOnly
        case micOff
    }

    var channelName: String
    var serverName: String
    var startedAt: Date
    var status: Status
}

#if os(iOS)
nonisolated struct CallActivityAttributes: ActivityAttributes {
    typealias ContentState = CallActivityState
}
#endif
