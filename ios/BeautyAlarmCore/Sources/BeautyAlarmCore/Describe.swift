import Foundation

public enum Describe {
    /// Index 0 is Monday, ISO weekday 1.
    public static let weekdays = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
    ]

    /// "Every day", "Weekdays", or "Mon, Wed, Fri".
    public static func days(_ days: Set<Int>) -> String {
        if days == Set(1...7) { return "Every day" }
        if days == Set(1...5) { return "Weekdays" }
        if days == [6, 7] { return "Weekends" }
        return days.sorted().map { String(weekdays[$0 - 1].prefix(3)) }.joined(separator: ", ")
    }

    /// What a routine applies, in order (D8a). One product carries its brand;
    /// several drop theirs, because three names with three brands is a wall.
    public static func products(_ products: [(name: String, brand: String)]) -> String {
        if products.count == 1, let only = products.first {
            return only.brand.isEmpty ? only.name : "\(only.name) · \(only.brand)"
        }
        return products.map(\.name).joined(separator: " → ")
    }

    public static func count(_ n: Int, _ unit: String) -> String {
        "\(n) \(unit)\(n == 1 ? "" : "s")"
    }
}
