#if os(iOS)
import Foundation
import Security

/// Copies of the Sunset Gym game state that outlive the app's own files.
///
/// Two places, because neither covers everything:
/// - The iPhone's Keychain, automatically and without setup. iOS has kept Keychain items when an app is
///   deleted for as long as it has existed, but Apple does not promise it, and large data does not belong
///   there, so it holds the game state only.
/// - A folder the wearer picks (iCloud Drive, for example), which also takes the progress photos and
///   survives a lost phone.
///
/// Everything here runs on `queue`, one job at a time, so a later save can never be overtaken by an
/// earlier one.
enum GymBackup {
    struct Envelope: Codable { let savedAt: Double; let state: String }
    struct Entry: Encodable { let id: String; let place: String; let savedAt: Double; let days: Int }
    struct Info: Encodable { let last: Double?; let folder: String?; let folderLast: Double?; let folderError: Bool }
    enum Failure: Error { case keychain(OSStatus), noFolder, unreadable }

    static let queue = DispatchQueue(label: "sunset-gym.backup", qos: .utility)

    /// Runs `work` on the backup queue and hands its result back.
    static func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result(catching: work)) }
        }
    }

    // MARK: - Game state

    /// The number of game days in a state, or nil when the text is not a game state at all.
    static func dayCount(_ state: String) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any] else { return nil }
        return (root["days"] as? [String: Any])?.count ?? 0
    }

    private static func object(_ state: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(state.utf8))) as? [String: Any]
    }

    private static func text(_ root: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
    }

    /// True while a workout is running in this game.
    static func hasRun(_ state: String?) -> Bool {
        (state.flatMap(object)?["gym"] as? [String: Any])?["run"] is [String: Any]
    }

    /// A copy never brings a workout back that was still running when it was made.
    static func withoutRun(_ state: String) throws -> String {
        guard var root = object(state) else { throw Failure.unreadable }
        if var gym = root["gym"] as? [String: Any] { gym["run"] = NSNull(); root["gym"] = gym }
        return try text(root)
    }

    /// The game as text for the clipboard, in the form the web version reads and writes too.
    static func exported(_ state: String) throws -> String {
        guard var root = object(try withoutRun(state)) else { throw Failure.unreadable }
        root["sunset"] = 1
        return try text(root)
    }

    /// Adds what is missing from an exported game: days, measurements, the profile, and the workouts when
    /// there are none yet. Nothing that exists is changed. Nil when the text is not an exported game.
    static func merged(_ current: String?, with text: String) throws -> (state: String, added: Int)? {
        guard let other = object(text), other["sunset"] as? Int == 1,
              let days = other["days"] as? [String: Any], let meas = other["meas"] as? [String: Any] else { return nil }
        var root = current.flatMap(object) ?? ["days": [String: Any](), "meas": [String: Any]()]
        var added = 0
        for (key, source) in [("days", days), ("meas", meas)] {
            var own = root[key] as? [String: Any] ?? [:]
            for (day, value) in source where own[day] == nil && value is [String: Any]
                && day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                own[day] = value
                added += 1
            }
            root[key] = own
        }
        if !(root["prof"] is [String: Any]), let prof = other["prof"] as? [String: Any] { root["prof"] = prof; added += 1 }
        let gym = root["gym"] as? [String: Any]
        let empty = (gym?["ses"] as? [Any] ?? []).isEmpty && !(gym?["run"] is [String: Any])
        if empty, var new = other["gym"] as? [String: Any], let ses = new["ses"] as? [Any], new["plans"] is [Any] {
            new["run"] = NSNull()
            root["gym"] = new
            added += ses.count
        }
        return (try self.text(root), added)
    }

    // MARK: - Keychain

    /// `latest` is the newest copy, `previous` the one before today's first save (or before a save that
    /// suddenly held fewer days), `beforeRestore` what was there when an older copy was loaded.
    enum Slot: String, CaseIterable { case latest, previous, beforeRestore }

    private static func query(_ slot: Slot) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "sunset-gym.backup",
         kSecAttrAccount as String: slot.rawValue]
    }

    /// Nil means "no copy there". Any other Keychain problem throws, so a failed read is never mistaken
    /// for an empty one.
    static func read(_ slot: Slot) throws -> Envelope? {
        var q = query(slot)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        // A build signed without Keychain access has no copies either, and must still be able to start.
        if status == errSecItemNotFound || status == errSecMissingEntitlement { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure.keychain(status) }
        guard let plain = try? (data as NSData).decompressed(using: .zlib) as Data,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: plain) else { return nil }
        return envelope
    }

    static func write(_ envelope: Envelope, to slot: Slot) throws {
        let data = try (JSONEncoder().encode(envelope) as NSData).compressed(using: .zlib) as Data
        // Update in place first: delete-then-add would leave no copy at all if the add failed.
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(query(slot) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(slot).merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// Called after every save of the game: refreshes the Keychain copy and, when chosen, the folder copy.
    static func stateSaved(_ state: String) {
        queue.async {
            guard let days = dayCount(state) else { return }
            let now = Date()
            do {
                if let old = try read(.latest) {
                    let sameDay = Calendar.current.isDate(Date(timeIntervalSince1970: old.savedAt), inSameDayAs: now)
                    if !sameDay || days < (dayCount(old.state) ?? 0) { try write(old, to: .previous) }
                }
                try write(Envelope(savedAt: now.timeIntervalSince1970, state: state), to: .latest)
            } catch { NSLog("Sunset Gym: Keychain backup failed: \(error)") }
            if hasFolder { try? writeFolder(state: state) }
        }
    }

    /// The copy to bring back when the app's own file is gone or unreadable.
    static func newestUsable() throws -> Envelope? {
        for slot in [Slot.latest, .previous] {
            if let e = try read(slot), dayCount(e.state) != nil { return e }
        }
        return nil
    }

    // MARK: - Folder

    private static let bookmarkKey = "sunsetGym.backup.folder"
    private static let installKey = "sunsetGym.backup.install"
    private static let folderLastKey = "sunsetGym.backup.folderLast"
    private static let folderErrorKey = "sunsetGym.backup.folderError"
    private static let prefix = "sunset-gym-"
    private static let photosName = "sunset-gym-fotos.json"
    private static let keepFiles = 30

    static var hasFolder: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// A short tag per installation. A fresh install must never overwrite the file the old one wrote today.
    private static var install: String {
        if let s = UserDefaults.standard.string(forKey: installKey) { return s }
        let s = String(UUID().uuidString.prefix(4)).lowercased()
        UserDefaults.standard.set(s, forKey: installKey)
        return s
    }

    static func saveFolder(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: folderLastKey)
        UserDefaults.standard.set(false, forKey: folderErrorKey)
    }

    private static func withFolder<T>(_ work: (URL) throws -> T) throws -> T {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { throw Failure.noFolder }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        return try work(url)
    }

    /// Coordinated, so a file iCloud has not downloaded yet is fetched first.
    private static func readFile(_ url: URL) throws -> Data {
        var outer: NSError?
        var result: Result<Data, Error> = .failure(Failure.unreadable)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &outer) { u in
            result = Result { try Data(contentsOf: u) }
        }
        if let outer { throw outer }
        return try result.get()
    }

    private static func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .map { BackupSync.iCloudPlaceholderRealName($0) ?? $0 }
    }

    /// `sunset-gym-2027-01-01-a1b2.json`; the photo file and everything else in the folder is not one.
    static func isStateFile(_ name: String) -> Bool {
        name.range(of: #"^sunset-gym-\d{4}-\d{2}-\d{2}-[0-9a-f]{4}\.json$"#, options: .regularExpression) != nil
    }

    static func filesToPrune(_ names: [String], keep: Int = 30) -> [String] {
        Array(names.filter(isStateFile).sorted(by: >).dropFirst(keep))
    }

    private static func writeFolder(state: String) throws {
        do {
            try withFolder { folder in
                let now = Date()
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd"
                let file = folder.appendingPathComponent("\(prefix)\(f.string(from: now))-\(install).json")
                try JSONEncoder().encode(Envelope(savedAt: now.timeIntervalSince1970, state: state))
                    .write(to: file, options: .atomic)
                for old in filesToPrune((try? names(in: folder)) ?? [], keep: keepFiles) {
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent(old))
                }
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: folderLastKey)
            }
            UserDefaults.standard.set(false, forKey: folderErrorKey)
        } catch {
            UserDefaults.standard.set(true, forKey: folderErrorKey)
            throw error
        }
    }

    /// Replaces the folder's photo file. The page sends every photo it holds, already as JSON.
    static func writePhotos(_ json: String) throws {
        try withFolder { try Data(json.utf8).write(to: $0.appendingPathComponent(photosName), options: .atomic) }
    }

    /// The folder's photos as JSON, or "[]" when it has none. A file that is there but cannot be read
    /// throws: the page must then not replace it.
    static func readPhotos() throws -> String {
        try withFolder { folder in
            guard try names(in: folder).contains(photosName) else { return "[]" }
            return String(decoding: try readFile(folder.appendingPathComponent(photosName)), as: UTF8.self)
        }
    }

    // MARK: - Food diary

    private static let foodPrefix = "ernaehrung-"

    /// Puts the food diary beside the game's copies, one file per installation, so a fresh install never
    /// replaces what an earlier one wrote.
    static func foodSaved(_ data: Data) {
        queue.async {
            guard hasFolder else { return }
            do {
                try withFolder { try data.write(to: $0.appendingPathComponent("\(foodPrefix)\(install).json"), options: .atomic) }
            } catch { NSLog("Food diary copy failed: \(error)") }
        }
    }

    /// The food diaries other installations left in the folder.
    static func foodCopies() throws -> [Data] {
        try withFolder { folder in
            try names(in: folder)
                .filter { $0.hasPrefix(foodPrefix) && $0.hasSuffix(".json") && $0 != "\(foodPrefix)\(install).json" }
                .map { try readFile(folder.appendingPathComponent($0)) }
        }
    }

    // MARK: - What the page shows

    static func info() -> Info {
        let label = try? withFolder { $0.lastPathComponent == "com~apple~CloudDocs" ? "iCloud Drive" : $0.lastPathComponent }
        let last = UserDefaults.standard.double(forKey: folderLastKey)
        return Info(last: (try? read(.latest))?.savedAt,
                    folder: hasFolder ? (label ?? "?") : nil,
                    folderLast: last > 0 ? last : nil,
                    folderError: hasFolder && (label == nil || UserDefaults.standard.bool(forKey: folderErrorKey)))
    }

    /// Every copy that can be loaded, newest first. Unreadable ones are left out.
    static func entries() -> [Entry] {
        var out: [Entry] = []
        for slot in Slot.allCases {
            if let e = try? read(slot), let n = dayCount(e.state) {
                out.append(Entry(id: "k:\(slot.rawValue)", place: slot == .beforeRestore ? "vor dem Laden" : "iPhone",
                                 savedAt: e.savedAt, days: n))
            }
        }
        if hasFolder {
            try? withFolder { folder in
                for name in try names(in: folder).filter(isStateFile).sorted(by: >).prefix(7) {
                    guard let data = try? readFile(folder.appendingPathComponent(name)),
                          let e = try? JSONDecoder().decode(Envelope.self, from: data),
                          let n = dayCount(e.state) else { continue }
                    out.append(Entry(id: "f:\(name)", place: "Ordner", savedAt: e.savedAt, days: n))
                }
            }
        }
        return out.sorted { $0.savedAt > $1.savedAt }
    }

    /// The state of one copy. `current` is kept as its own copy first, so loading can be taken back.
    static func load(_ id: String, replacing current: String) throws -> String {
        let envelope: Envelope?
        if id.hasPrefix("k:"), let slot = Slot(rawValue: String(id.dropFirst(2))) {
            envelope = try read(slot)
        } else {
            let name = String(id.dropFirst(2))
            guard id.hasPrefix("f:"), isStateFile(name) else { throw Failure.unreadable }
            envelope = try withFolder {
                try JSONDecoder().decode(Envelope.self, from: readFile($0.appendingPathComponent(name)))
            }
        }
        guard let envelope, dayCount(envelope.state) != nil else { throw Failure.unreadable }
        try write(Envelope(savedAt: Date().timeIntervalSince1970, state: current), to: .beforeRestore)
        return envelope.state
    }
}
#endif
