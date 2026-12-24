import Foundation
#if os(iOS)
import ActivityKit
#endif

// where a call stands, for its live activity
enum CallActivityPhase: Equatable {
    case over
    // on the way into a call, or back into one after the connection dropped. an activity that is up
    // stays up: in the background ios would not let the app start another
    case connecting
    case inCall(Call)

    struct Call: Equatable {
        let channelId: Int
        let channelName: String
        let serverName: String
        let status: CallActivityState.Status
    }
}

extension SessionStore {
    var callActivityPhase: CallActivityPhase {
        switch callPhase {
        case .idle, .leaving:
            return .over
        case .switching, .joining, .signalling, .awaitingRejoin:
            return .connecting
        case .consuming(let channelId), .inCall(let channelId):
            return .inCall(CallActivityPhase.Call(
                channelId: channelId,
                channelName: channel(channelId)?.name ?? "",
                serverName: displayName,
                status: callActivityStatus
            ))
        }
    }

    // someone muted is not expecting to be heard, so the mic being off as well is no news to them
    private var callActivityStatus: CallActivityState.Status {
        if soundMuted {
            return .deafened
        }

        if micMuted {
            return .muted
        }

        return isMicOff ? .micOff : .connected
    }
}

extension ServerListStore {
    // moving to another server's call has both of them at it for a moment
    var callActivityPhase: CallActivityPhase {
        let phases = sessions.map(\.callActivityPhase).filter { $0 != .over }

        return phases.first { $0 != .connecting } ?? phases.first ?? .over
    }
}

#if os(iOS)
// the call in the dynamic island and on the lock screen. ios's own mic indicator goes away with the
// mic, which looked as if the call had ended
enum CallActivity {
    private static var isFollowing = false
    // the one that is up. a device is only ever in one call
    private static var shown: (channelId: Int, state: CallActivityState)?

    static func start(servers: ServerListStore) {
        guard !isFollowing else {
            return
        }

        isFollowing = true

        Task {
            // left behind by a crash
            await end()

            for await phase in Observations({ servers.callActivityPhase }) {
                await show(phase)
            }
        }
    }

    // the app being closed from the app switcher ends the call, and the activity would stay up for
    // hours. there is no time after this returns
    static func endBeforeExit() {
        let ended = DispatchSemaphore(value: 0)

        Task.detached {
            await end()
            ended.signal()
        }

        _ = ended.wait(timeout: .now() + 1)
    }

    private static func show(_ phase: CallActivityPhase) async {
        switch phase {
        case .over:
            shown = nil
            await end()
        case .connecting:
            guard var shown else {
                return
            }

            shown.state.status = .connecting
            self.shown = shown
            await update(shown.state)
        case .inCall(let call):
            await show(call)
        }
    }

    private static func show(_ call: CallActivityPhase.Call) async {
        // a call that comes back after a dropped connection goes on counting
        let startedAt = shown?.channelId == call.channelId ? shown?.state.startedAt : nil
        let state = CallActivityState(
            channelName: call.channelName,
            serverName: call.serverName,
            startedAt: startedAt ?? .now,
            status: call.status
        )

        if shown != nil {
            shown = (call.channelId, state)
            await update(state)
            return
        }

        do {
            _ = try Activity.request(
                attributes: CallActivityAttributes(),
                content: ActivityContent(state: state, staleDate: nil)
            )
            shown = (call.channelId, state)
        } catch {
            // turned off for the app in settings, among others
            Log.voice.notice("no live activity for the call: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated private static func update(_ state: CallActivityState) async {
        for activity in Activity<CallActivityAttributes>.activities {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    nonisolated private static func end() async {
        for activity in Activity<CallActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
