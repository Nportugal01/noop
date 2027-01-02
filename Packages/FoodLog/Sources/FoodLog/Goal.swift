import Foundation

/// What to reach on one day.
public struct Goal: Codable, Equatable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double

    public init(kcal: Double, protein: Double, carbs: Double, fat: Double) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    public enum Aim: String, CaseIterable, Sendable { case lose, keep, gain }

    /// Daily life including training, as a multiple of the resting energy.
    public enum Activity: Double, CaseIterable, Sendable { case low = 1.4, medium = 1.6, high = 1.8 }

    /// A starting point, not a prescription: resting energy by Mifflin-St Jeor (1990) times the activity,
    /// 15 % less to lose fat or 10 % more to gain. Never below the resting energy, and no deficit under 18.
    public static func suggested(kg: Double, cm: Double, age: Int, sex: String, activity: Activity, aim: Aim) -> Goal {
        let base = 10 * kg + 6.25 * cm - 5 * Double(age)
        let resting = base + (sex == "male" ? 5 : sex == "female" ? -161 : -78)
        let factor = aim == .gain ? 1.1 : aim == .lose && age >= 18 ? 0.85 : 1
        let kcal = (max(resting, resting * activity.rawValue * factor) / 10).rounded() * 10
        let protein = proteinTarget(kg: kg, cm: cm)
        let fat = (kcal * 0.3 / 9).rounded()
        return Goal(kcal: kcal, protein: protein, carbs: max(0, ((kcal - protein * 4 - fat * 9) / 4).rounded()), fat: fat)
    }

    /// The same rule as `protein` in sunset-gym.html: 1.6 g per kg, where weight above a BMI of 27 does not
    /// count, in steps of 5 g. Once a goal is saved here the game shows that one instead of its own.
    public static func proteinTarget(kg: Double, cm: Double) -> Double {
        (1.6 * min(kg, 27 * (cm / 100) * (cm / 100)) / 5).rounded() * 5
    }
}
