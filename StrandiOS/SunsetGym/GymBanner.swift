#if os(iOS)
import Combine
import Foundation
import UserNotifications

/// The Lock Screen banner of a workout in Sunset Gym. It carries the same content as a Lift Log session
/// and is shown by the same controller (`pushLiftActivity`), so there is never a second banner.
@MainActor
final class GymBanner {
    static let shared = GymBanner()

    /// What the page sends. `end` is set while resting.
    struct Content: Decodable {
        let rest: Bool
        let exercise: String
        let status: String
        let detail: String
        let next: String
        let start: Double
        let end: Double?
    }

    /// Fires after `content` changed.
    let changed = PassthroughSubject<Void, Never>()
    private(set) var content: Content?

    private init() {}

    func set(_ content: Content?) {
        self.content = content
        changed.send()
    }

    func state(bpm: Int?) -> LiftActivityAttributes.ContentState? {
        guard let c = content else { return nil }
        return LiftActivityAttributes.ContentState(
            isResting: c.rest,
            exercise: c.exercise,
            status: c.status,
            detail: c.detail.isEmpty ? nil : c.detail,
            bpm: bpm,
            next: c.next,
            stageStartedAt: Date(timeIntervalSince1970: c.start),
            restEndsAt: c.end.map { Date(timeIntervalSince1970: $0) })
    }
}

/// The game's planned local reminders. The page sends the whole list each time; this replaces the old one.
/// It never asks for permission itself: the rest timer does that in the first workout.
@MainActor
enum GymReminders {
    struct Item: Decodable { let id: String; let at: Double; let title: String; let text: String }

    private static let prefix = "sunset-gym.plan."
    private static var job: Task<Void, Never>?

    static func plan(_ items: [Item]) {
        let before = job
        job = Task { @MainActor in
            await before?.value
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            for item in items.prefix(12) {
                let date = Date(timeIntervalSince1970: item.at)
                guard date > Date() else { continue }
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = item.text
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                try? await center.add(UNNotificationRequest(
                    identifier: prefix + item.id, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }
    }
}
#endif
