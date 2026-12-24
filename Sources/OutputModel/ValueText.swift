// Values typed by hand.

import Foundation
import UCNetCore

public enum ValueText {
    /// The position (0...1) for a typed text: "-3,5" or "off" for levels, "L 20",
    /// "R20" or "C" for the pan (S and D in Italian), "80" percent for the width.
    /// Nil when it is not a value.
    public static func position(of text: String, for field: Field) -> Float? {
        var text = text.lowercased().replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: ",", with: ".")
        for unit in ["db", "%"] { text = text.replacingOccurrences(of: unit, with: "") }
        text = text.components(separatedBy: .whitespaces).joined()
        if field.isLevel {
            if ["off", "spento", "-inf", "-\u{221E}"].contains(text) { return 0 }
            guard let decibels = number(text) else { return nil }
            return FaderScale.position(of: decibels)
        }
        if field == .pan {
            if ["c", "0"].contains(text) { return 0.5 }
            let isLeft = text.hasPrefix("l") || text.hasPrefix("s") || text.hasPrefix("-")
            let isRight = text.hasPrefix("r") || text.hasPrefix("d") || text.hasPrefix("+")
            guard isLeft || isRight, let amount = number(String(text.dropFirst())), (0...100).contains(amount) else { return nil }
            return Float(0.5 + (isLeft ? -amount : amount) / 200)
        }
        guard let percent = number(text), (0...100).contains(percent) else { return nil }
        return Float(percent / 100)
    }

    private static func number(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }
}
