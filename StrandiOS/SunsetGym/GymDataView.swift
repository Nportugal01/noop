#if os(iOS)
import SwiftUI
import StrandDesign
import UIKit

/// More > "Gym-Daten": the sync with NOOP, the copies of the game and moving it to or from the web version.
/// The game is German only, so this screen is too, and its text stays out of the string catalog.
struct GymDataView: View {
    static let title = "Gym-Daten"
    private static let loadTitle = "Diese Kopie laden?"

    @AppStorage(SunsetGymBridge.syncTextKey) private var syncText = ""
    @AppStorage(SunsetGymBridge.syncOkKey) private var syncOk = true
    @State private var info: GymBackup.Info?
    @State private var entries: [GymBackup.Entry]?
    @State private var busy = false
    @State private var message: String?
    @State private var chosen: GymBackup.Entry?
    @State private var confirmLoad = false

    var body: some View {
        ScreenScaffold(title: LocalizedStringKey(Self.title), subtitle: nil) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                syncCard
                backupCard
                copiesCard
                moveCard
            }
        }
        .task { await refresh() }
        .alert(Text(verbatim: Self.title), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(role: .cancel) {} label: { german("OK") }
        } message: { Text(verbatim: message ?? "") }
        .alert(german(Self.loadTitle), isPresented: $confirmLoad, presenting: chosen) { entry in
            Button(role: .destructive) { load(entry) } label: { german("Jetzigen Stand ersetzen") }
            Button(role: .cancel) {} label: { german("Abbrechen") }
        } message: { entry in
            german("Dein Gym geht zurück auf den Stand vom \(Self.time(entry.savedAt)). Der jetzige Stand bleibt als «vor dem Laden» in der Liste.")
        }
    }

    // MARK: - Cards

    private var syncCard: some View {
        card("Abgleich mit NOOP") {
            note("Schlaf, Erholung, Schritte, Trainings, Gewicht, Fettanteil und VO2max kommen automatisch aus NOOP ins Gym.")
            if !syncText.isEmpty {
                Text(verbatim: syncText)
                    .font(StrandFont.body)
                    .foregroundStyle(syncOk ? StrandPalette.textPrimary : StrandPalette.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            button("Jetzt abgleichen", "arrow.triangle.2.circlepath") {
                if let bridge = SunsetGymBridge.current {
                    bridge.requestSync()
                } else {
                    message = "Öffne zuerst einmal den Tab «Gym». Dort gleicht es sich von selbst ab."
                }
            }
        }
    }

    private var backupCard: some View {
        card("Automatische Sicherung") {
            note("Nach jeder Änderung legt das Gym eine Kopie auf deinem iPhone ab. Sicherer ist zusätzlich ein Ordner in iCloud Drive. Dort landen auch deine Vergleichsfotos.")
            if let info {
                line(info.last.map { "Letzte Kopie auf dem iPhone: \(Self.time($0))." }
                     ?? "Noch keine Kopie. Sie entsteht mit der nächsten Änderung.")
                if let folder = info.folder {
                    if info.folderError {
                        line("Der Ordner «\(folder)» ist nicht erreichbar. Wähle ihn neu.", warn: true)
                    } else {
                        line(info.folderLast.map { "Letzte Kopie im Ordner «\(folder)»: \(Self.time($0))." }
                             ?? "Ordner «\(folder)» ist gewählt.")
                    }
                }
            }
            button(info?.folder == nil ? "Ordner wählen" : "Anderen Ordner wählen", "folder") { pickFolder() }
        }
    }

    private var copiesCard: some View {
        card("Kopie laden") {
            if let entries {
                if entries.isEmpty { note("Es gibt noch keine Kopie.") }
                ForEach(entries, id: \.id) { entry in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: Self.time(entry.savedAt))
                                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                            german("\(entry.place), \(entry.days) \(entry.days == 1 ? "Tag" : "Tage")")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer(minLength: 8)
                        button("Laden", nil) { chosen = entry; confirmLoad = true }
                    }
                }
            } else {
                note("Hol einen früheren Stand zurück, zum Beispiel nach einem Fehler.")
                button("Kopien anzeigen", "clock.arrow.circlepath") { listCopies() }
            }
        }
    }

    private var moveCard: some View {
        card("Spielstand umziehen") {
            note("Für die Web-Version oder ein anderes Gerät. Beim Einfügen kommt nur dazu, was hier fehlt.")
            button("Spielstand kopieren", "doc.on.doc") { copyState() }
            button("Aus der Zwischenablage einfügen", "doc.on.clipboard") { pasteState() }
        }
    }

    // MARK: - Actions

    private func refresh() async { info = try? await GymBackup.run { GymBackup.info() } }

    private func listCopies() {
        busy = true
        Task {
            entries = (try? await GymBackup.run { GymBackup.entries() }) ?? []
            busy = false
        }
    }

    private func pickFolder() {
        Task {
            guard let url = await DocumentPicker.pickFolder() else { return }
            do {
                try GymBackup.saveFolder(url)
                if let state = SunsetGymBridge.savedState() { GymBackup.stateSaved(state) }
                SunsetGymBridge.folderPicked()
                if entries != nil { listCopies() }
            } catch { message = "Dieser Ordner geht nicht. Wähle einen anderen." }
            await refresh()
        }
    }

    private func load(_ entry: GymBackup.Entry) {
        guard !GymBackup.hasRun(SunsetGymBridge.savedState()) else {
            message = "Beende zuerst dein Training im Gym."
            return
        }
        busy = true
        Task {
            do {
                let current = SunsetGymBridge.savedState() ?? #"{"days":{},"meas":{}}"#
                let state = try await GymBackup.run {
                    try GymBackup.withoutRun(try GymBackup.load(entry.id, replacing: current))
                }
                try SunsetGymBridge.replaceState(state)
                message = "Die Kopie ist geladen."
            } catch { message = "Diese Kopie konnte nicht geladen werden. Dein jetziger Stand ist unverändert." }
            listCopies()
            await refresh()
        }
    }

    private func copyState() {
        guard let state = SunsetGymBridge.savedState(), let text = try? GymBackup.exported(state) else {
            message = "Es gibt noch keinen Spielstand."
            return
        }
        UIPasteboard.general.string = text
        message = "Kopiert. Füge den Text in der anderen App ein."
    }

    private func pasteState() {
        guard !GymBackup.hasRun(SunsetGymBridge.savedState()) else {
            message = "Beende zuerst dein Training im Gym."
            return
        }
        guard let text = UIPasteboard.general.string,
              let result = try? GymBackup.merged(SunsetGymBridge.savedState(), with: text) else {
            message = "In der Zwischenablage liegt kein Spielstand. Kopiere ihn zuerst in der anderen App."
            return
        }
        guard result.added > 0 else { message = "Hier ist schon alles vorhanden."; return }
        do {
            try SunsetGymBridge.replaceState(result.state)
            message = "\(result.added) Einträge übernommen."
        } catch { message = "Das hat nicht geklappt. Dein jetziger Stand ist unverändert." }
    }

    // MARK: - Pieces

    /// Text in the game's one language, kept out of the string catalog on purpose.
    private func german(_ text: String) -> Text { Text(verbatim: text) }

    private static func time(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds)
            .formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "de_CH")))
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: @escaping () -> C) -> some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ text: String, warn: Bool = false) -> some View {
        Text(verbatim: text)
            .font(StrandFont.footnote)
            .foregroundStyle(warn ? StrandPalette.statusWarning : StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, _ icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let icon {
                Label { Text(verbatim: title) } icon: { Image(systemName: icon) }
            } else {
                Text(verbatim: title)
            }
        }
        .buttonStyle(NoopButtonStyle(.secondary))
        .disabled(busy)
    }
}
#endif
