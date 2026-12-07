import Foundation

// Slice F1 (P-b): a percentage change is shown, signed and coloured by the
// number as it is displayed, not by the unrounded value. A move of −0.04% shown
// to one decimal reads "0.0%", with no sign, no arrow and the flat colour —
// never "−0.0%" in red. Every other value prints exactly as the old
// `String(format: "%+.Nf%%")` did.

public enum PercentText {
    /// Which way a change points once rounded to `decimals` places.
    public enum Direction: Equatable, Sendable { case up, down, flat }

    /// `fraction` × 100 rounded to `decimals` places is zero.
    public static func roundsToZero(_ fraction: Double, decimals: Int) -> Bool {
        let shown = String(format: "%.\(decimals)f", abs(fraction) * 100)
        return Double(shown) == 0
    }

    public static func direction(_ fraction: Double, decimals: Int) -> Direction {
        if roundsToZero(fraction, decimals: decimals) || !fraction.isFinite { return .flat }
        return fraction > 0 ? .up : .down
    }

    /// "+1.2%", "−0.3%" (ASCII minus, as before), and "0.0%" when it rounds to zero.
    public static func signed(_ fraction: Double, decimals: Int) -> String {
        if roundsToZero(fraction, decimals: decimals) { return String(format: "%.\(decimals)f%%", 0.0) }
        return String(format: "%+.\(decimals)f%%", fraction * 100)
    }

    /// The same for spoken text: "+1.2 percent", "0.0 percent".
    public static func signedSpoken(_ fraction: Double, decimals: Int) -> String {
        if roundsToZero(fraction, decimals: decimals) { return String(format: "%.\(decimals)f percent", 0.0) }
        return String(format: "%+.\(decimals)f percent", fraction * 100)
    }

    /// A change already in percent units (−0.98 means −0.98%), printed without
    /// converting to a fraction and back, so the last digit is exactly what
    /// `String(format: "%+.Nf%%", points)` prints; "0.00%" when it rounds to zero.
    public static func signedPoints(_ points: Double, decimals: Int) -> String {
        let shown = String(format: "%.\(decimals)f", abs(points))
        if Double(shown) == 0 { return String(format: "%.\(decimals)f%%", 0.0) }
        return String(format: "%+.\(decimals)f%%", points)
    }

    /// A difference between two percentages, in points: "+12.3 pts", and
    /// "0.0 pts" when it rounds to zero. `fraction` is 0.123 for 12.3 points.
    public static func signedPts(_ fraction: Double, decimals: Int) -> String {
        if roundsToZero(fraction, decimals: decimals) { return String(format: "%.\(decimals)f pts", 0.0) }
        return String(format: "%+.\(decimals)f pts", fraction * 100)
    }

    /// A level rather than a change ("15.1%", "-3.2%"): a minus only when the
    /// figure shown is not zero, and never a plus.
    public static func plain(_ fraction: Double, decimals: Int) -> String {
        if roundsToZero(fraction, decimals: decimals) { return String(format: "%.\(decimals)f%%", 0.0) }
        return String(format: "%.\(decimals)f%%", fraction * 100)
    }

    /// Without a sign, for a figure whose direction is shown by an arrow: "1.23%".
    public static func magnitude(_ fraction: Double, decimals: Int) -> String {
        String(format: "%.\(decimals)f%%", abs(fraction) * 100)
    }
}
