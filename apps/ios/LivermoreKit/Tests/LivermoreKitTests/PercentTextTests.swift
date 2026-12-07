import Foundation
import Testing

@testable import LivermoreKit

// Slice F1 (P-b): a change that rounds to zero is shown "0.0%" with no sign and
// the flat direction; every other value prints exactly as the old formatters did.

@Suite struct PercentTextTests {
    @Test func zeroRoundingShowsNoSign() {
        #expect(PercentText.signed(-0.0004, decimals: 1) == "0.0%")
        #expect(PercentText.signed(0.0004, decimals: 1) == "0.0%")
        #expect(PercentText.signed(0, decimals: 1) == "0.0%")
        #expect(PercentText.signed(-0.00004, decimals: 2) == "0.00%")
        #expect(PercentText.direction(-0.0004, decimals: 1) == .flat)
        #expect(PercentText.direction(-0.00004, decimals: 2) == .flat)
        #expect(PercentText.signedSpoken(-0.0004, decimals: 1) == "0.0 percent")
    }

    @Test func justAboveZeroKeepsItsSign() {
        #expect(PercentText.signed(-0.0006, decimals: 1) == "-0.1%")
        #expect(PercentText.signed(0.0006, decimals: 1) == "+0.1%")
        #expect(PercentText.direction(-0.0006, decimals: 1) == .down)
        #expect(PercentText.direction(0.0006, decimals: 1) == .up)
        // At two places the same value is not zero.
        #expect(PercentText.signed(-0.0004, decimals: 2) == "-0.04%")
        #expect(PercentText.direction(-0.0004, decimals: 2) == .down)
    }

    @Test func magnitudeIsUnsigned() {
        #expect(PercentText.magnitude(-0.0123, decimals: 2) == "1.23%")
        #expect(PercentText.magnitude(0.0147, decimals: 2) == "1.47%")
    }

    /// Old and new agree character for character over −5% to +5% in 0.01-point
    /// steps, at every decimal setting in use, except where the old text was a
    /// signed zero ("+0.0%", "-0.00%").
    @Test func matchesTheOldFormattersExceptSignedZero() {
        var differences = 0
        for decimals in [1, 2] {
            for step in -500...500 {
                for nudge in [-0.00004, 0.0, 0.00004] {
                    let fraction = Double(step) / 10_000 + nudge / 100
                    let old = String(format: "%+.\(decimals)f%%", fraction * 100)
                    let new = PercentText.signed(fraction, decimals: decimals)
                    let oldIsZero = Double(old.dropLast()) == 0
                    if oldIsZero {
                        #expect(new == String(format: "%.\(decimals)f%%", 0.0))
                        if new != old { differences += 1 }
                    } else {
                        #expect(new == old, "\(fraction) at \(decimals) dp: \(old) vs \(new)")
                    }
                    let oldSpoken = String(format: "%+.\(decimals)f percent", fraction * 100)
                    if !oldIsZero { #expect(PercentText.signedSpoken(fraction, decimals: decimals) == oldSpoken) }
                    let oldPlain = String(format: "%.\(decimals)f%%", fraction * 100)
                    if Double(oldPlain.dropLast()) == 0 {
                        #expect(PercentText.plain(fraction, decimals: decimals) == String(format: "%.\(decimals)f%%", 0.0))
                    } else {
                        #expect(PercentText.plain(fraction, decimals: decimals) == oldPlain)
                    }
                    // The unsigned form used beside an arrow is unchanged everywhere.
                    #expect(PercentText.magnitude(fraction, decimals: decimals) == String(format: "%.\(decimals)f%%", abs(fraction) * 100))
                }
            }
        }
        #expect(differences > 0)
    }

    /// Values already in percent units print exactly as `%+.2f%%` did, with no
    /// fraction round trip (7.525 stays "+7.53%"), except a signed zero.
    @Test func pointsMatchTheOldFormatterExceptSignedZero() {
        #expect(PercentText.signedPoints(7.525, decimals: 2) == String(format: "%+.2f%%", 7.525))
        #expect(PercentText.signedPoints(-0.004, decimals: 2) == "0.00%")
        for step in -500_000...500_000 where step % 7 == 0 || abs(step) < 2_000 {
            let points = Double(step) / 1_000
            let old = String(format: "%+.2f%%", points)
            let new = PercentText.signedPoints(points, decimals: 2)
            if Double(old.dropLast()) == 0 {
                #expect(new == "0.00%")
            } else if new != old {
                Issue.record("\(points): \(old) vs \(new)")
                return
            }
        }
    }

    /// Each formatter and the direction that colours it agree for every value:
    /// the text carries a sign exactly when the direction is up or down (F2, P-b).
    @Test func textAndDirectionAgreeForEveryFormatter() {
        for decimals in [1, 2] {
            for step in -300...300 {
                for nudge in [-0.00004, 0.0, 0.00004] {
                    let fraction = Double(step) / 10_000 + nudge / 100
                    let direction = PercentText.direction(fraction, decimals: decimals)
                    for text in [PercentText.signed(fraction, decimals: decimals),
                                 PercentText.signedPts(fraction, decimals: decimals),
                                 PercentText.signedSpoken(fraction, decimals: decimals)] {
                        switch direction {
                        case .up: #expect(text.hasPrefix("+"), "\(fraction): \(text)")
                        case .down: #expect(text.hasPrefix("-"), "\(fraction): \(text)")
                        case .flat: #expect(!text.hasPrefix("+") && !text.hasPrefix("-"), "\(fraction): \(text)")
                        }
                    }
                }
            }
        }
    }

    /// "pts" prints as `%+.1f pts` did, except a signed zero.
    @Test func pointsUnitMatchesTheOldFormatterExceptSignedZero() {
        #expect(PercentText.signedPts(0.026, decimals: 1) == "+2.6 pts")
        #expect(PercentText.signedPts(-0.0004, decimals: 1) == "0.0 pts")
        for step in -500...500 {
            let fraction = Double(step) / 10_000
            let old = String(format: "%+.1f pts", fraction * 100)
            let new = PercentText.signedPts(fraction, decimals: 1)
            if Double(old.dropLast(4)) == 0 { #expect(new == "0.0 pts") } else { #expect(new == old) }
        }
    }

    /// Ask's sector picture prints "5 days" through `signed` at one decimal
    /// and colours it by `direction` at one decimal (F3): the text is what
    /// `"%+.1f%%"` printed, except a signed zero, and a printed zero is flat.
    @Test func askFiveDayLineMatchesTheOldFormatAndItsColour() {
        #expect(PercentText.signed(-0.0376, decimals: 1) == "-3.8%")
        #expect(PercentText.signed(-0.0004, decimals: 1) == "0.0%")
        #expect(PercentText.direction(-0.0004, decimals: 1) == .flat)
        for step in -2_000...2_000 {
            let r = Double(step) / 100_000
            let old = String(format: "%+.1f%%", r * 100)
            let new = PercentText.signed(r, decimals: 1)
            let direction = PercentText.direction(r, decimals: 1)
            if Double(old.dropLast()) == 0 {
                #expect(new == "0.0%")
                #expect(direction == .flat)
            } else {
                #expect(new == old)
                #expect(direction == (r > 0 ? .up : .down))
            }
        }
    }

    @Test func panelPercentFollowsTheRule() {
        #expect(MarketPanelMath.percent(0.0123) == "+1.23%")
        #expect(MarketPanelMath.percent(-0.00004) == "0.00%")
    }
}
