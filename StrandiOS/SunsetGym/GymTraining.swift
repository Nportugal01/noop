#if os(iOS)
import Foundation
import UIKit
import UserNotifications
import WebKit

/// What a running workout in Sunset Gym needs from the phone and the strap: the live pulse, a rest alarm
/// that also fires with the screen off, and a screen that stays on.
@MainActor
final class GymTraining {
    private weak var model: AppModel?
    private var ticker: Timer?
    private var samples: [[Int]] = []
    private var restTask: Task<Void, Never>?
    private static let restId = "sunset-gym.rest"

    /// Six hours at one reading a second.
    private static let maxSamples = 21_600

    /// Starts noting the pulse once a second. NOOP's `bpm` only publishes when it CHANGES, so a steady
    /// pulse has to be sampled rather than observed. Calling it again while running does nothing.
    func start(_ model: AppModel) {
        guard ticker == nil else { return }
        self.model = model
        samples = []
        model.startRealtimeHR()
        UIApplication.shared.isIdleTimerDisabled = true
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.note() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func stop() {
        cancelRest()
        guard ticker != nil else { return }
        ticker?.invalidate()
        ticker = nil
        model?.stopRealtimeHR()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func note() {
        guard let bpm = model?.bpm else { return }
        samples.append([Int(Date().timeIntervalSince1970), bpm])
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
    }

    func samples(since ts: Int) -> [[Int]] { samples.filter { $0[0] > ts } }

    /// Buzzes the strap when the rest is over and, when the game is not on screen, shows a notification.
    func rest(seconds: Int, text: String, buzz: Bool) {
        cancelRest()
        guard seconds > 0, seconds <= 7200 else { return }
        let center = UNUserNotificationCenter.current()
        restTask = Task { @MainActor [weak self] in
            let end = Date().addingTimeInterval(TimeInterval(seconds))
            if (try? await center.requestAuthorization(options: [.alert, .sound])) == true {
                let left = end.timeIntervalSinceNow
                guard !Task.isCancelled, left > 0 else { return }
                let content = UNMutableNotificationContent()
                content.title = "Sunset Gym"
                content.body = text
                content.sound = .default
                try? await center.add(UNNotificationRequest(
                    identifier: Self.restId, content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, left), repeats: false)))
                if Task.isCancelled { center.removePendingNotificationRequests(withIdentifiers: [Self.restId]); return }
            }
            try? await Task.sleep(nanoseconds: UInt64(max(0, end.timeIntervalSinceNow) * 1_000_000_000))
            guard !Task.isCancelled, buzz else { return }
            self?.model?.buzz(loops: 2)
        }
    }

    func cancelRest() {
        restTask?.cancel()
        restTask = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.restId])
    }
}

/// The exercise data and pictures bundled by `Tools/fetch_gym_exercises.sh`. Only file names of the
/// expected form are served, so the page can reach nothing else in the bundle.
final class GymExercises: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "gym-bild"

    private nonisolated static let folder = Bundle.main.url(forResource: "Uebungen", withExtension: nil)

    /// The exercise list as JSON, or "[]" in a build made without it.
    nonisolated static func list() -> String {
        guard let url = folder?.appendingPathComponent("uebungen.json"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "[]" }
        return text
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url,
              url.lastPathComponent.range(of: #"^[a-z0-9-]+\.webp$"#, options: .regularExpression) != nil,
              let file = Self.folder?.appendingPathComponent(url.lastPathComponent),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: "image/webp", expectedContentLength: data.count,
                                    textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
#endif
