import Foundation

/// Numbers in text fields (`Documentation/reports/app-meshing.md`, section 10, finding 1): a field shows a stored value
/// in the user's locale and reads back what it shows ("0,006", "1 234,5" and "−0,5" in Swedish), so what is written is
/// what was typed.
public enum NumberEntry {
    /// How a field shows a stored value: up to 15 significant digits, in `locale`.
    public static func format(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.significantDigits(1...15)).locale(locale))
    }

    /// The number `text` means in `locale`, or nil (empty, not a number, not finite). Where the locale uses "." neither
    /// as its decimal nor as its grouping separator, "." is read as a decimal point: "0.006" in Swedish is 0.006, never 6.
    /// An exponent ("1,5e-3") is read with the decimal point too.
    public static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let decimal = locale.decimalSeparator ?? "."
        let grouping = locale.groupingSeparator ?? ""
        if trimmed.contains(where: { $0 == "e" || $0 == "E" }) || (decimal != "." && grouping != "." && trimmed.contains(".")) {
            return posix(decimal == "." ? trimmed : trimmed.replacingOccurrences(of: decimal, with: "."))
        }
        // The locale's parser stops at the first character it cannot read ("12abc" gives 12, session 21), so only the
        // locale's digits, separators, spaces and signs pass, with one decimal separator at most.
        let allowed = Set("0123456789+-\u{2212} \u{00A0}\u{202F}" + decimal + grouping)
        guard trimmed.allSatisfy({ allowed.contains($0) }), trimmed.components(separatedBy: decimal).count <= 2 else {
            return nil
        }
        let strategy = FloatingPointFormatStyle<Double>(locale: locale).parseStrategy
        // The locale's own minus sign may be U+2212 ("−0,5"); a typed "-" means the same.
        for candidate in [trimmed, trimmed.replacingOccurrences(of: "-", with: "\u{2212}"),
                          trimmed.replacingOccurrences(of: "\u{2212}", with: "-")] {
            if let value = try? strategy.parse(candidate), value.isFinite { return value }
        }
        return nil
    }

    /// True when `new` really differs from `old`: a value rounded for display must not rewrite a case.
    public static func differs(_ new: Double, from old: Double) -> Bool {
        abs(new - old) > 1e-12 * max(1, abs(old))
    }

    private static func posix(_ text: String) -> Double? {
        let plain = text.replacingOccurrences(of: "\u{2212}", with: "-")
        guard plain.allSatisfy({ "0123456789.+-eE".contains($0) }), let value = Double(plain), value.isFinite else {
            return nil
        }
        return value
    }
}
