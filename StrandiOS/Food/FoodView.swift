#if os(iOS)
import Charts
import FoodLog
import StrandDesign
import SwiftUI

/// More > "Ernährung": what was eaten on one day, meal by meal, against the day's goal.
struct FoodView: View {
    static let title = "Ernährung"

    private enum Sheet: Identifiable {
        case add(Meal), edit(FoodEntry), settings
        var id: String {
            switch self {
            case .add(let meal): "add-\(meal.rawValue)"
            case .edit(let entry): entry.id.uuidString
            case .settings: "settings"
            }
        }
    }

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var store = FoodStore.shared
    @State private var daysBack = 0
    @State private var sheet: Sheet?

    private var date: Date { Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()) ?? Date() }
    private var day: String { FoodStore.day(date) }

    var body: some View {
        ScreenScaffold(title: LocalizedStringKey(Self.title), subtitle: nil) {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                DayNavBar(selectedOffset: daysBack, today: Date()) { daysBack = max(0, $0) }
                if store.unreadable { warning("Dein Tagebuch ist gerade nicht lesbar. Starte die App neu. Bis dahin wird nichts gespeichert.") }
                if store.saveFailed { warning("Die letzte Änderung konnte nicht gespeichert werden. Prüfe den freien Speicher.") }
                summary
                ForEach(Meal.allCases, id: \.self) { mealCard($0) }
                week
                footer
            }
        }
        .task { store.repo = repo }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add(let meal): FoodAddView(day: day, meal: meal)
            case .edit(let entry):
                NavigationStack { FoodAmountView(entry: entry, isNew: false) { _ in self.sheet = nil } }
            case .settings: FoodSettingsView(profile: profile)
            }
        }
    }

    // MARK: - Summary

    private var summary: some View {
        let total = store.diary.total(on: day)
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                if let goal = store.diary.goal {
                    let left = goal.kcal - total.kcal
                    HStack(alignment: .firstTextBaseline) {
                        bigNumber(abs(left), left >= 0 ? "kcal übrig" : "kcal über dem Ziel")
                        Spacer(minLength: NoopMetrics.space2)
                        german("\(FoodText.number(total.kcal)) von \(FoodText.number(goal.kcal))")
                            .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
                    }
                    FoodBar(value: total.kcal, goal: goal.kcal, color: left >= 0 ? StrandPalette.accent : StrandPalette.statusWarning, height: 10)
                    HStack(alignment: .top, spacing: NoopMetrics.space4) {
                        macro("Protein", total.protein, goal.protein, StrandPalette.accent)
                        macro("Kohlenhydrate", total.carbs, goal.carbs, StrandPalette.metricAmber)
                        macro("Fett", total.fat, goal.fat, StrandPalette.metricCyan)
                    }
                } else {
                    bigNumber(total.kcal, "kcal gegessen")
                    german(FoodText.macros(total)).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    Button { sheet = .settings } label: { german("Tagesziel festlegen") }
                        .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                }
            }
        }
    }

    private func bigNumber(_ value: Double, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
            german(FoodText.number(value)).font(StrandFont.number(38)).foregroundStyle(StrandPalette.textPrimary)
            german(label).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func macro(_ name: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            german(name).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
            german("\(FoodText.number(value)) / \(FoodText.number(goal)) g")
                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            FoodBar(value: value, goal: goal, color: color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Meals

    private func mealCard(_ meal: Meal) -> some View {
        let entries = store.diary.entries(on: day, meal)
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                HStack {
                    german(meal.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: NoopMetrics.space2)
                    if !entries.isEmpty {
                        german("\(FoodText.number(store.diary.total(on: day, meal).kcal)) kcal")
                            .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Button { sheet = .add(meal) } label: {
                        Image(systemName: "plus").font(StrandFont.headline).foregroundStyle(StrandPalette.accent)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(german("\(meal.title): Essen hinzufügen"))
                }
                ForEach(entries) { entry in
                    Button { sheet = .edit(entry) } label: { FoodRow(food: entry.food, amount: entry.amount) }
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                        .contextMenu {
                            Button(role: .destructive) { store.change { $0.removeEntry(entry.id) } } label: {
                                Label { german("Löschen") } icon: { Image(systemName: "trash") }
                            }
                        }
                }
                if entries.isEmpty, let last = store.diary.lastDay(with: meal, before: day), let date = FoodStore.date(last) {
                    Button { store.change { $0.copy(meal, from: last, to: day) } } label: {
                        Label { german("Übernehmen vom \(FoodText.day(date))") } icon: { Image(systemName: "doc.on.doc") }
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Week

    private var week: some View {
        let days: [(date: Date, total: Nutrients, logged: Bool)] = (0..<7).reversed().compactMap { back in
            guard let d = Calendar.current.date(byAdding: .day, value: -back, to: date) else { return nil }
            let key = FoodStore.day(d)
            return (d, store.diary.total(on: key), !store.diary.entries(on: key).isEmpty)
        }
        // Today is not over yet, so it would pull the average down.
        let today = FoodStore.day(Date())
        let full = days.filter { $0.logged && FoodStore.day($0.date) != today }
        return Group {
            if !full.isEmpty {
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        german("Letzte 7 Tage").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Chart {
                            ForEach(days, id: \.date) { d in
                                BarMark(x: .value("Tag", FoodText.shortDay(d.date)), y: .value("kcal", d.total.kcal), width: .ratio(0.55))
                                    .foregroundStyle(StrandPalette.accent)
                                    .cornerRadius(4)
                            }
                            if let goal = store.diary.goal {
                                RuleMark(y: .value("Ziel", goal.kcal))
                                    .foregroundStyle(StrandPalette.textSecondary)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            }
                        }
                        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
                        .frame(height: 130)
                        let n = Double(full.count)
                        german("Schnitt an \(full.count == 1 ? "1 Tag" : "\(full.count) Tagen") mit Einträgen: \(FoodText.number(full.reduce(0) { $0 + $1.total.kcal } / n)) kcal und \(FoodText.number(full.reduce(0) { $0 + $1.total.protein } / n)) g Protein. Heute zählt noch nicht mit.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            if store.diary.goal != nil {
                Button { sheet = .settings } label: {
                    Label { german("Ziel und Einstellungen") } icon: { Image(systemName: "slider.horizontal.3") }
                }
                .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
            }
            FoodCredit()
        }
    }

    private func warning(_ text: String) -> some View {
        german(text).font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarning)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The notice the Open Database License asks for.
struct FoodCredit: View {
    var body: some View {
        if let url = URL(string: "https://openfoodfacts.org") {
            Link(destination: url) {
                german("Nährwerte: Open Food Facts, Open Database License. Die Angaben stammen von Freiwilligen und können Fehler haben.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif
