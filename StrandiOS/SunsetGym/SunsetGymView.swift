#if os(iOS)
import SwiftUI
import UIKit
import WebKit
import WhoopStore

/// Sunset Gym: a personal fitness game that lives inside NOOP as its own tab. The game itself is one
/// bundled, offline HTML file (`sunset-gym.html`); this file shows it and hands it the daily values,
/// workouts and logged sets NOOP already holds. Reads only. Nothing leaves the phone: the page's
/// content policy forbids every network request, and navigation away from the file is refused below.
struct SunsetGymView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var bridge = SunsetGymBridge()

    var body: some View {
        SunsetGymWebView(bridge: bridge, repo: repo, profile: profile)
            .background(Color(red: 0.153, green: 0.737, blue: 0.796).ignoresSafeArea())
            // New strap data landed, or the app came back: let the game pull again.
            .onChange(of: repo.refreshSeq) { _, _ in bridge.requestSync() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { bridge.requestSync() }
            }
    }
}

private struct SunsetGymWebView: UIViewRepresentable {
    let bridge: SunsetGymBridge
    let repo: Repository
    let profile: ProfileStore

    func makeUIView(context: Context) -> WKWebView {
        bridge.repo = repo
        bridge.profile = profile
        let config = WKWebViewConfiguration()
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "gym")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = bridge
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        bridge.web = web
        if let url = Bundle.main.url(forResource: "sunset-gym", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url)
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: ()) {
        web.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

/// Answers the page's four requests: load / save the game state, hand over NOOP's values, copy text.
@MainActor
final class SunsetGymBridge: NSObject, ObservableObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    weak var web: WKWebView?
    weak var repo: Repository?
    weak var profile: ProfileStore?

    private struct Request: Decodable { let op: String; let state: String? }

    private struct Payload: Encodable {
        struct Day: Encodable { let day: String; let sleepMin: Double?; let recovery: Double?; let steps: Int? }
        struct Workout: Encodable { let a: Int; let b: Int; let sport: String; let hr: Int?; let zones: [Double]? }
        struct Sleep: Encodable { let a: Int; let b: Int }
        struct LiftSet: Encodable { let ex: String; let kg: Double?; let reps: Int?; let legs: Bool }
        struct Lift: Encodable { let a: Int; let b: Int; let sets: [LiftSet] }
        struct Value: Encodable { let day: String; let value: Double }
        struct Person: Encodable { let age: Int; let h: Double; let sex: String }
        let days: [Day]
        let workouts: [Workout]
        let sleeps: [Sleep]
        let lifts: [Lift]
        let vo2: [Value]
        let hrMax: Double
        let profile: Person?
    }

    /// How far back every sync reaches. Older game days stay as they were saved.
    private static let daysBack = 28
    /// Lift history is read further back so a "new best" is judged against real earlier sets.
    private static let liftDaysBack = 365

    func requestSync() {
        web?.evaluateJavaScript("window.gymSync && window.gymSync(); null", completionHandler: nil)
    }

    // MARK: - Page requests

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame,
              let text = message.body as? String,
              let request = try? JSONDecoder().decode(Request.self, from: Data(text.utf8)) else {
            replyHandler(nil, "bad request")
            return
        }
        switch request.op {
        case "load":
            do { replyHandler(try loadState(), nil) } catch { replyHandler(nil, error.localizedDescription) }
        case "save":
            do {
                guard let state = request.state else { throw CocoaError(.coderInvalidValue) }
                try saveState(state)
                replyHandler("true", nil)
            } catch { replyHandler(nil, error.localizedDescription) }
        case "copy":
            UIPasteboard.general.string = request.state
            replyHandler("true", nil)
        case "noop":
            Task { @MainActor in
                do {
                    let data = try JSONEncoder().encode(await self.payload())
                    replyHandler(String(decoding: data, as: UTF8.self), nil)
                } catch { replyHandler(nil, error.localizedDescription) }
            }
        default:
            replyHandler(nil, "unknown request")
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
    }

    /// iOS may drop a background web page to free memory; show it again instead of a blank tab.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // MARK: - Game state (one JSON file beside NOOP's own data)

    private func stateURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("sunset-gym.json")
    }

    private func loadState() throws -> String {
        let url = try stateURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return "null" }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func saveState(_ json: String) throws {
        try Data(json.utf8).write(to: stateURL(), options: .atomic)
    }

    // MARK: - NOOP values

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func payload() async -> Payload {
        guard let repo else {
            return Payload(days: [], workouts: [], sleeps: [], lifts: [], vo2: [], hrMax: 190, profile: nil)
        }
        let now = Date()
        let nowTs = Int(now.timeIntervalSince1970)
        let fromTs = nowTs - Self.daysBack * 86_400
        let fromDay = Self.dayFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(fromTs)))
        let today = Self.dayFormatter.string(from: now)

        let days = repo.days.filter { $0.day >= fromDay && $0.day <= today }.map {
            Payload.Day(day: $0.day, sleepMin: $0.totalSleepMin, recovery: $0.recovery, steps: $0.steps)
        }
        let workouts = await repo.workoutRows(days: Self.daysBack).map {
            Payload.Workout(a: $0.startTs, b: $0.endTs, sport: $0.sport, hr: $0.avgHr,
                            zones: WorkoutZones.percents($0.zonesJSON))
        }
        let sleeps = repo.sleeps.filter { $0.endTs >= fromTs }.map {
            Payload.Sleep(a: $0.effectiveStartTs, b: $0.endTs)
        }

        var lifts: [Payload.Lift] = []
        if let store = await repo.storeHandle() {
            let sessions = (try? await store.liftSessions(deviceId: repo.deviceId,
                                                          fromTs: nowTs - Self.liftDaysBack * 86_400,
                                                          toTs: nowTs)) ?? []
            for session in sessions {
                guard let end = session.endTs else { continue }   // still running
                let sets = ((try? await store.liftSets(sessionId: session.id)) ?? [])
                    .filter { !$0.isWarmup }
                    .map { Payload.LiftSet(ex: $0.exercise, kg: $0.weightKg, reps: $0.reps,
                                           legs: $0.primaryMuscle?.region == .legs) }
                lifts.append(Payload.Lift(a: session.startTs, b: end, sets: sets))
            }
        }

        // The on-device estimate first; a measured Apple Health value for the same day replaces it.
        var vo2: [String: Double] = [:]
        for p in await repo.exploreSeries(key: "vo2max_est", source: "my-whoop", days: Self.daysBack) { vo2[p.day] = p.value }
        for p in await repo.exploreSeries(key: "vo2max", source: "apple-health", days: Self.daysBack) { vo2[p.day] = p.value }

        let age = profile?.age ?? 30
        let override = profile?.hrMaxOverride ?? 0
        return Payload(days: days, workouts: workouts, sleeps: sleeps, lifts: lifts,
                       vo2: vo2.keys.sorted().map { Payload.Value(day: $0, value: vo2[$0] ?? 0) },
                       hrMax: override > 0 ? Double(override) : 208 - 0.7 * Double(age),
                       profile: profile.map { Payload.Person(age: $0.age, h: $0.heightCm, sex: $0.sex) })
    }
}
#endif
