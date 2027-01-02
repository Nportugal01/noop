#if os(iOS)
import SwiftUI
import UIKit
import WebKit
import WhoopStore

/// Sunset Gym: a personal fitness game that lives inside NOOP as its own tab. The game itself is one
/// bundled, offline HTML file (`sunset-gym.html`); this file shows it and hands it the daily values,
/// workouts and logged sets NOOP already holds. It only reads NOOP's data. The page itself cannot reach
/// the network: its content policy forbids every request, and navigation away is refused below. The one
/// way out is a question typed on the game's Coach screen, which goes through NOOP's own opt-in Coach
/// (the wearer's key, provider and data consent) and never anywhere else.
struct SunsetGymView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var coach: AICoachEngine
    @EnvironmentObject private var router: NavRouter
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var bridge = SunsetGymBridge()

    var body: some View {
        SunsetGymWebView(bridge: bridge, model: model, repo: repo, profile: profile, coach: coach, router: router)
            .background(Color(red: 0.725, green: 0.341, blue: 0.247).ignoresSafeArea())
            // New strap data landed, or the app came back: let the game pull again.
            .onChange(of: repo.refreshSeq) { _, _ in bridge.requestSync() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { bridge.requestSync() }
            }
    }
}

private struct SunsetGymWebView: UIViewRepresentable {
    let bridge: SunsetGymBridge
    let model: AppModel
    let repo: Repository
    let profile: ProfileStore
    let coach: AICoachEngine
    let router: NavRouter

    func makeUIView(context: Context) -> WKWebView {
        bridge.model = model
        bridge.repo = repo
        bridge.profile = profile
        bridge.coach = coach
        bridge.router = router
        let config = WKWebViewConfiguration()
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "gym")
        config.setURLSchemeHandler(GymExercises(), forURLScheme: GymExercises.scheme)
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = bridge
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        bridge.web = web
        SunsetGymBridge.current = bridge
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

/// Answers the page's requests: load / save the game state, hand over NOOP's values, and pass a Coach
/// question to NOOP's Coach.
@MainActor
final class SunsetGymBridge: NSObject, ObservableObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    /// The bridge of the game's tab, for the "Gym-Daten" screen in the More menu. Nil until the tab was opened.
    fileprivate(set) static weak var current: SunsetGymBridge?
    weak var web: WKWebView?
    weak var model: AppModel?
    weak var repo: Repository?
    private let training = GymTraining()
    /// Another game was put in place and the page has not started again yet. Until then it still holds the
    /// old one, and must not save it over the new.
    private var replacing = false
    weak var profile: ProfileStore?
    weak var coach: AICoachEngine?
    weak var router: NavRouter?

    private struct Request: Decodable { let op: String; let state: String? }

    private struct Pulse: Encodable { let bpm: Int?; let strap: Bool; let s: [[Int]] }
    private struct Rest: Decodable { let sec: Int; let text: String; let buzz: Bool }
    private struct CoachInfo: Encodable { let on: Bool; let ready: Bool; let consent: Bool }
    private struct CoachQuestion: Decodable {
        struct Turn: Decodable { let role: String; let content: String }
        let system: String
        let context: String
        let messages: [Turn]
    }
    /// Exactly one of the two is set. `error` is a short code the page turns into its own words.
    private struct CoachReply: Encodable { var text: String?; var error: String? }

    private struct Payload: Encodable {
        struct Day: Encodable { let day: String; let sleepMin: Double?; let recovery: Double?; let steps: Int? }
        struct Workout: Encodable { let a: Int; let b: Int; let sport: String; let hr: Int?; let zones: [Double]? }
        struct Sleep: Encodable { let a: Int; let b: Int }
        struct LiftSet: Encodable { let ex: String; let kg: Double?; let reps: Int?; let legs: Bool }
        struct Lift: Encodable { let a: Int; let b: Int; let sets: [LiftSet] }
        struct Value: Encodable { let day: String; let value: Double }
        /// The goals and daily totals of the "Ernährung" screen. `goal` is the protein goal.
        struct Food: Encodable { let goal: Double?; let kcalGoal: Double?; let protein: [Value]; let kcal: [Value] }
        struct Person: Encodable { let age: Int; let h: Double; let sex: String }
        let days: [Day]
        let workouts: [Workout]
        let sleeps: [Sleep]
        let lifts: [Lift]
        let vo2: [Value]
        let weight: [Value]
        let fat: [Value]
        let hrMax: Double
        let profile: Person?
        let food: Food?
    }

    private struct SyncStatus: Decodable { let t: String; let ok: Bool }
    /// What the page last said about its sync, shown on the "Gym-Daten" screen.
    static let syncTextKey = "sunsetGym.sync.text"
    static let syncOkKey = "sunsetGym.sync.ok"
    /// Set when a new backup folder was picked, until the page has put its photos there.
    private static let freshFolderKey = "sunsetGym.backup.freshFolder"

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
            replacing = false
            Task { @MainActor in
                do { replyHandler(try await self.loadState(), nil) } catch { replyHandler(nil, error.localizedDescription) }
            }
        case "save":
            guard !replacing else { replyHandler(nil, "replaced"); return }
            do {
                guard let state = request.state else { throw CocoaError(.coderInvalidValue) }
                try Self.saveState(state)
                GymBackup.stateSaved(state)
                replyHandler("true", nil)
            } catch { replyHandler(nil, error.localizedDescription) }
        case "noop":
            Task { @MainActor in
                do {
                    let data = try JSONEncoder().encode(await self.payload())
                    replyHandler(String(decoding: data, as: UTF8.self), nil)
                } catch { replyHandler(nil, error.localizedDescription) }
            }
        case "credit":
            // The visible credit link the exercise data's license asks for.
            if let url = URL(string: "https://repdb.co") { UIApplication.shared.open(url) }
            replyHandler("true", nil)
        case "exercises":
            Task.detached {
                let list = GymExercises.list()
                await MainActor.run { replyHandler(list, nil) }
            }
        case "live":
            if request.state == "on", let model { training.start(model) } else { training.stop() }
            replyHandler("true", nil)
        case "pulse":
            let since = Int(request.state ?? "") ?? 0
            replyHandler(Self.json(Pulse(bpm: model?.bpm, strap: model?.live.connected == true,
                                          s: training.samples(since: since))), nil)
        case "pulseRange":
            guard let range = request.state?.split(separator: ",").compactMap({ Int($0) }), range.count == 2,
                  range[1] >= range[0], range[1] - range[0] <= 86_400 else {
                replyHandler(nil, "bad request")
                return
            }
            Task { @MainActor in
                let stored = await self.repo?.hrSamples(from: range[0], to: range[1], limit: 90_000) ?? []
                replyHandler(Self.json(stored.map { [$0.ts, $0.bpm] }), nil)
            }
        case "banner":
            let content = request.state.flatMap { try? JSONDecoder().decode(GymBanner.Content.self, from: Data($0.utf8)) }
            GymBanner.shared.set(content)
            replyHandler("true", nil)
        case "remind":
            if let text = request.state,
               let items = try? JSONDecoder().decode([GymReminders.Item].self, from: Data(text.utf8)) {
                GymReminders.plan(items)
            }
            replyHandler("true", nil)
        case "status":
            if let text = request.state, let status = try? JSONDecoder().decode(SyncStatus.self, from: Data(text.utf8)) {
                UserDefaults.standard.set(status.t, forKey: Self.syncTextKey)
                UserDefaults.standard.set(status.ok, forKey: Self.syncOkKey)
            }
            replyHandler("true", nil)
        case "rest":
            if let text = request.state, let rest = try? JSONDecoder().decode(Rest.self, from: Data(text.utf8)) {
                training.rest(seconds: rest.sec, text: rest.text, buzz: rest.buzz)
            } else { training.cancelRest() }
            replyHandler("true", nil)
        case "backupInfo":
            let restored = restoredFrom
            restoredFrom = nil
            let fresh = UserDefaults.standard.bool(forKey: Self.freshFolderKey)
            UserDefaults.standard.removeObject(forKey: Self.freshFolderKey)
            answer(replyHandler) { BackupInfo(restored: restored, fresh: fresh, info: GymBackup.info()) }
        case "photosRead":
            Task { @MainActor in
                do { replyHandler(try await GymBackup.run { try GymBackup.readPhotos() }, nil) }
                catch { replyHandler(nil, error.localizedDescription) }
            }
        case "photosSave":
            let photos = request.state ?? "[]"
            answer(replyHandler) { try GymBackup.writePhotos(photos); return true }
        case "coachInfo":
            let info = CoachInfo(on: CoachBriefScheduler.coachMasterEnabled,
                                 ready: coach?.isConfigured ?? false,
                                 consent: coach?.dataConsent ?? false)
            replyHandler(Self.json(info), nil)
        case "openCoach":
            router?.openCoach()
            replyHandler("true", nil)
        case "coach":
            guard let state = request.state,
                  let question = try? JSONDecoder().decode(CoachQuestion.self, from: Data(state.utf8)) else {
                replyHandler(nil, "bad request")
                return
            }
            Task { @MainActor in replyHandler(Self.json(await self.coachReply(question)), nil) }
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

    // MARK: - Backup

    private struct BackupInfo: Encodable { let restored: Double?; let fresh: Bool; let info: GymBackup.Info }

    /// When the game state was brought back from a copy on this start: the time of that copy.
    private var restoredFrom: Double?

    /// Does backup work off the main thread and sends its result to the page.
    private func answer<T: Encodable>(_ reply: @escaping @MainActor @Sendable (Any?, String?) -> Void,
                                      _ work: @escaping () throws -> T) {
        Task { @MainActor in
            do { reply(Self.json(try await GymBackup.run(work)), nil) } catch { reply(nil, error.localizedDescription) }
        }
    }

    // MARK: - Coach

    private static func json<T: Encodable>(_ value: T) -> String {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    private func coachReply(_ question: CoachQuestion) async -> CoachReply {
        guard let coach else { return CoachReply(error: "off") }
        let turns = question.messages.map {
            (role: $0.role == "assistant" ? ChatMessage.Role.assistant : .user, content: $0.content)
        }
        do {
            let text = try await coach.replyForGym(system: question.system, gameContext: question.context,
                                                   turns: turns)
            return text.isEmpty ? CoachReply(error: "other") : CoachReply(text: text)
        } catch let error as AICoachError {
            switch error {
            case .noKey: return CoachReply(error: "off")
            case .badKey: return CoachReply(error: "key")
            case .rateLimited: return CoachReply(error: "rate")
            case .network: return CoachReply(error: "net")
            default: return CoachReply(error: "other")
            }
        } catch { return CoachReply(error: "net") }
    }

    // MARK: - Game state (one JSON file beside NOOP's own data)

    private static func stateURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("sunset-gym.json")
    }

    /// The saved game. When the file is gone (the app was deleted and installed again) or damaged, the
    /// newest copy takes its place. A file or Keychain that cannot be READ right now throws instead: the
    /// page then refuses to start, rather than saving an empty game over the real one.
    private func loadState() async throws -> String {
        let url = try Self.stateURL()
        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists {
            let data = try Data(contentsOf: url)
            let text = String(decoding: data, as: UTF8.self)
            if GymBackup.dayCount(text) != nil { return text }
        }
        guard let copy = try await GymBackup.run({ try GymBackup.newestUsable() }) else {
            if exists { throw CocoaError(.fileReadCorruptFile) }
            return "null"
        }
        if exists {
            let aside = url.deletingLastPathComponent()
                .appendingPathComponent("sunset-gym-defekt-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: url, to: aside)
        }
        try Self.saveState(copy.state)
        restoredFrom = copy.savedAt
        return copy.state
    }

    private static func saveState(_ json: String) throws {
        try Data(json.utf8).write(to: stateURL(), options: .atomic)
    }

    // MARK: - For the "Gym-Daten" screen

    /// The saved game as JSON, or nil when there is none yet.
    static func savedState() -> String? {
        guard let url = try? stateURL(), let data = try? Data(contentsOf: url) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return GymBackup.dayCount(text) == nil ? nil : text
    }

    /// Puts another game in place and lets the page start again with it.
    static func replaceState(_ json: String) throws {
        try saveState(json)
        GymBackup.stateSaved(json)
        current?.replacing = true
        current?.training.stop()
        GymBanner.shared.set(nil)
        current?.web?.reload()
    }

    /// Tells the page that a new folder was picked, now or when it is opened next.
    static func folderPicked() {
        UserDefaults.standard.set(true, forKey: freshFolderKey)
        current?.web?.evaluateJavaScript("window.gymFolder && window.gymFolder(); null", completionHandler: nil)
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
            return Payload(days: [], workouts: [], sleeps: [], lifts: [], vo2: [], weight: [], fat: [], hrMax: 190, profile: nil, food: nil)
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

        // Body weight and body fat NOOP already holds from Apple Health. The page keeps what was typed in by hand.
        let weight = await repo.exploreSeries(key: "weight", source: "apple-health", days: Self.daysBack)
            .map { Payload.Value(day: $0.day, value: $0.value) }
        let fat = await repo.exploreSeries(key: "body_fat", source: "apple-health", days: Self.daysBack)
            .map { Payload.Value(day: $0.day, value: $0.value) }

        let age = profile?.age ?? 30
        let override = profile?.hrMaxOverride ?? 0
        return Payload(days: days, workouts: workouts, sleeps: sleeps, lifts: lifts,
                       vo2: vo2.keys.sorted().map { Payload.Value(day: $0, value: vo2[$0] ?? 0) },
                       weight: weight, fat: fat,
                       hrMax: override > 0 ? Double(override) : 208 - 0.7 * Double(age),
                       profile: profile.map { Payload.Person(age: $0.age, h: $0.heightCm, sex: $0.sex) },
                       food: Self.food(from: fromDay, to: today))
    }

    private static func food(from: String, to: String) -> Payload.Food {
        let diary = FoodStore.shared.diary
        let days = Dictionary(grouping: diary.entries.filter { $0.day >= from && $0.day <= to }, by: \.day)
        let eaten = days.keys.sorted()
        return Payload.Food(goal: diary.goal?.protein, kcalGoal: diary.goal?.kcal, protein: eaten.map { day in
            Payload.Value(day: day, value: (days[day] ?? []).reduce(0) { $0 + $1.nutrients.protein })
        }, kcal: eaten.map { day in
            Payload.Value(day: day, value: (days[day] ?? []).reduce(0) { $0 + $1.nutrients.kcal })
        })
    }
}
#endif
