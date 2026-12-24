import ActivityKit
import SwiftUI
import WidgetKit

struct CallActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CallActivityAttributes.self) { context in
            CallActivityRow(state: context.state)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StatusIcon(status: context.state.status)
                        .font(.title2)
                        .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.center) {
                    CallNames(state: context.state, alignment: .center)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    CallTimer(startedAt: context.state.startedAt)
                        .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    StatusText(status: context.state.status)
                }
            } compactLeading: {
                StatusIcon(status: context.state.status)
            } compactTrailing: {
                CallTimer(startedAt: context.state.startedAt)
            } minimal: {
                StatusIcon(status: context.state.status)
            }
        }
    }
}

private struct CallActivityRow: View {
    let state: CallActivityState

    var body: some View {
        HStack(spacing: 12) {
            StatusIcon(status: state.status)
                .font(.title2)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                CallNames(state: state, alignment: .leading)
                StatusText(status: state.status)
            }

            Spacer()

            CallTimer(startedAt: state.startedAt)
        }
    }
}

private struct CallNames: View {
    let state: CallActivityState
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment) {
            Text(state.channelName)
                .font(.headline)

            Text(state.serverName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

private struct CallTimer: View {
    let startedAt: Date

    var body: some View {
        // a timer asks for all the width there is, which pushed the island's sides apart
        Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
            .font(.subheadline)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 52, alignment: .trailing)
    }
}

private struct StatusText: View {
    let status: CallActivityState.Status

    var body: some View {
        Text(status.title)
            .font(.subheadline)
            .foregroundStyle(status.color)
    }
}

private struct StatusIcon: View {
    let status: CallActivityState.Status

    var body: some View {
        Image(systemName: status.systemImage)
            .foregroundStyle(status.color)
            .accessibilityLabel(status.title)
    }
}

private extension CallActivityState.Status {
    var title: LocalizedStringResource {
        switch self {
        case .connecting:
            "Connecting…"
        case .connected:
            "Voice Connected"
        case .muted:
            "Muted"
        case .deafened:
            "Deafened"
        case .micOff:
            "Your mic is off. Open Sharkord to talk."
        }
    }

    var systemImage: String {
        switch self {
        case .connecting:
            "ellipsis"
        case .connected:
            "mic.fill"
        case .muted:
            "mic.slash.fill"
        case .deafened:
            "headphones.slash"
        case .micOff:
            "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .connecting:
            .secondary
        case .connected:
            .green
        case .muted, .deafened:
            .red
        case .micOff:
            .orange
        }
    }
}
