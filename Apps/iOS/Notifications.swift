import Foundation
import UserNotifications
import AIUsageCore

enum LimitNotifications {
    static func requestAccess() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func deliver(_ events: [ThresholdCrossing], snapshot: UsageSnapshot, now: Date) {
        for event in events {
            let content = UNMutableNotificationContent()
            content.title = "\(event.providerLabel) \(event.window)"
            var body = "\(event.usedPct)% · \(event.level.word)"
            if let resets = snapshot.providers.first(where: { $0.id == event.providerID })?.window(named: event.window)?.resetsAt {
                body += " · resets \(resetCountdown(from: now, until: resets))"
            }
            content.body = body
            let request = UNNotificationRequest(
                identifier: "\(event.providerID)-\(event.window)-\(event.level.rawValue)",
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request)
        }
    }
}
