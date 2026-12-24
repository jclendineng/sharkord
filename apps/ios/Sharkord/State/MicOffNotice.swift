#if os(iOS)
import UserNotifications

// ios takes its mic indicator away along with the mic, which looks like the call ended, and
// nothing else tells someone on the home screen that the others stopped hearing them
nonisolated enum MicOffNotice {
    private static let identifier = "mic-off"

    static func show() {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your mic is off")
        content.body = String(localized: "Open Sharkord to talk. You can still hear the call.")
        content.sound = .default

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)

        UNUserNotificationCenter.current().add(request)
    }

    static func clear() {
        let center = UNUserNotificationCenter.current()

        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
#endif
