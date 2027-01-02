#if os(iOS)
import FoodLog
import StrandDesign
import SwiftUI

/// Text in the one language of this screen, kept out of the string catalog on purpose, like the game's.
func german(_ text: String) -> Text { Text(verbatim: text) }

enum FoodText {
    private static let locale = Locale(identifier: "de_CH")

    static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    }

    static func amount(_ value: Double, of food: Food) -> String {
        if Diary.isQuick(food) { return "Ohne Mengenangabe" }
        var text = "\(number(value, digits: 1)) \(food.unit)"
        if let portion = food.portion, portion > 0 {
            let count = (value / portion * 100).rounded() / 100
            if count >= 0.5, (count * 2).rounded() == count * 2 { text = "\(number(count, digits: 1)) × \(food.portionName ?? "Portion"), \(text)" }
        }
        return text
    }

    static func macros(_ n: Nutrients) -> String {
        "P \(number(n.protein)) g · K \(number(n.carbs)) g · F \(number(n.fat)) g"
    }

    /// Accepts a decimal comma as well as a point.
    static func parse(_ text: String) -> Double? {
        let value = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        return value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).weekday(.wide).day().month(.wide))
    }

    static func shortDay(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated))
    }
}

extension Meal {
    var title: String {
        switch self {
        case .breakfast: "Frühstück"
        case .lunch: "Mittagessen"
        case .dinner: "Abendessen"
        case .snacks: "Snacks"
        }
    }

    /// The meal it probably is right now.
    static var now: Meal {
        switch Calendar.current.component(.hour, from: Date()) {
        case 4..<11: .breakfast
        case 11..<15: .lunch
        case 17..<23: .dinner
        default: .snacks
        }
    }
}

struct FoodBar: View {
    let value: Double
    let goal: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(StrandPalette.surfaceInset)
                Capsule().fill(color).frame(width: g.size.width * min(1, goal > 0 ? value / goal : 0))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A labelled number with its unit. Keeps what was typed until it can be read as a number.
struct FoodNumberField: View {
    let title: String
    let unit: String
    @Binding var value: Double?
    @State private var text = ""

    var body: some View {
        HStack(spacing: NoopMetrics.space2) {
            german(title).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: NoopMetrics.space2)
            TextField(text: $text, prompt: Text(verbatim: "–")) { german(title) }
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: 110)
            german(unit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                .frame(minWidth: 30, alignment: .leading)
        }
        .frame(minHeight: 44)
        .onAppear { show(value) }
        .onChange(of: text) { _, new in value = FoodText.parse(new) }
        .onChange(of: value) { _, new in if new != FoodText.parse(text) { show(new) } }
    }

    private func show(_ value: Double?) {
        text = value.map { ($0 * 100).rounded() / 100 }.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }
}

/// One food in a list: name, brand and amount, energy.
struct FoodRow: View {
    let food: Food
    let amount: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                Text(verbatim: food.name).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary).lineLimit(2)
                Text(verbatim: [food.brand, FoodText.amount(amount, of: food)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary).lineLimit(1)
            }
            Spacer(minLength: NoopMetrics.space2)
            german("\(FoodText.number(food.per100.kcal * amount / 100)) kcal")
                .font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary).fixedSize()
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }
}

extension View {
    /// The form look shared by this screen's sheets.
    func foodForm() -> some View {
        scrollContentBackground(.hidden)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .tint(StrandPalette.accent)
            .scrollDismissesKeyboard(.immediately)
            .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
