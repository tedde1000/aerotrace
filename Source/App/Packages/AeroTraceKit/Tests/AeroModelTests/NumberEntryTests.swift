import Foundation
import Testing
@testable import AeroModel

private let swedish = Locale(identifier: "sv_SE")
private let english = Locale(identifier: "en_US")

/// What a field shows is what it reads back: grouping spaces and the typographic minus included (session 21).
@Test func aSwedishFieldReadsBackWhatItShows() {
    for value in [0.006, 1.15, 20, 1234.5, -0.5, 1_697_541, 0.0843762, 3, 0.25] {
        let shown = NumberEntry.format(value, locale: swedish)
        #expect(NumberEntry.parse(shown, locale: swedish) == value, "\(value) shown as \(shown)")
    }
}

@Test func swedishTypedForms() {
    #expect(NumberEntry.parse("0,006", locale: swedish) == 0.006)
    #expect(NumberEntry.parse("20", locale: swedish) == 20)
    #expect(NumberEntry.parse(" 1,3 ", locale: swedish) == 1.3)
    #expect(NumberEntry.parse("-0,5", locale: swedish) == -0.5)
    #expect(NumberEntry.parse("\u{2212}0,5", locale: swedish) == -0.5)
    // "." is not Swedish: it is read as the decimal point, never as grouping.
    #expect(NumberEntry.parse("0.006", locale: swedish) == 0.006)
    #expect(NumberEntry.parse("-1.5", locale: swedish) == -1.5)
    #expect(NumberEntry.parse("1,5e-3", locale: swedish) == 0.0015)
    #expect(NumberEntry.parse("1 234,5", locale: swedish) == 1234.5)
}

@Test func englishForms() {
    for value in [0.006, 1234.5, -0.5, 1_697_541] {
        #expect(NumberEntry.parse(NumberEntry.format(value, locale: english), locale: english) == value)
    }
    #expect(NumberEntry.parse("0.006", locale: english) == 0.006)
    #expect(NumberEntry.parse("1,234.5", locale: english) == 1234.5)
}

@Test func textThatIsNoNumberMeansNone() {
    // The locale's parser alone reads "12abc" as 12 and "1.2.3" as 1 (session 21).
    for text in ["", "  ", "abc", "12abc", "1.2.3", "1,2,3", "inf", "nan", "-", "e"] {
        #expect(NumberEntry.parse(text, locale: swedish) == nil, "\(text)")
    }
}

@Test func onlyARealChangeIsWritten() {
    #expect(!NumberEntry.differs(1.3, from: 1.3))
    #expect(!NumberEntry.differs(1.3 + 1e-15, from: 1.3))
    #expect(NumberEntry.differs(1.31, from: 1.3))
    #expect(NumberEntry.differs(0, from: 1e-9))
}
