import LivermoreKit
import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

// The website's palette (apps/web/src/app/globals.css), converted from OKLCH,
// with its own dark values — not an inverted copy of the light ones.
extension Color {
    init(light: UInt32, dark: UInt32) {
        func components(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255)
        }
        let l = components(light), d = components(dark)
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? d : l
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l
            return NSColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }

    /// Livermore blue: actions, selection, the strategy line on a chart.
    static let brand = Color(light: 0x0063D7, dark: 0x3B8EF5)
    /// Up, and good. Never used for anything that is not a gain or a pass.
    static let gain = Color(light: 0x007D33, dark: 0x22C373)
    /// Down, and bad.
    static let loss = Color(light: 0xC90019, dark: 0xF94144)
    /// Needs attention; neither good nor bad yet. The light value is dark
    /// enough to be read as text on the page and on its own tint (F1, K2:
    /// 5.37 : 1 on canvas, 4.56 on a 12% tint; the old #C37F00 was 3.12).
    static let caution = Color(light: 0x8F5C00, dark: 0xF5AE39)
    /// Livermore blue as a fill under white text: buttons, the selected chip
    /// or segment. In dark mode `brand` is too light for white text (3.29 : 1);
    /// this is 5.03. Blue text on a dark page stays `brand` (F1, K3).
    static let brandFill = Color(light: 0x0063D7, dark: 0x1F6CD6)

    /// The page behind everything.
    static let canvas = Color(light: 0xF6F9FB, dark: 0x090E11)
    /// A card on the page.
    static let surface = Color(light: 0xFFFFFF, dark: 0x0F171C)
    /// A tile or track inside a card.
    static let well = Color(light: 0xEFF2F4, dark: 0x182125)
    static let hairline = Color(light: 0xD6DBE0, dark: 0x293237)
    static let inkSecondary = Color(light: 0x636A71, dark: 0x9EA6AE)

    /// The always-dark payoff card on Consider a trade, and its inks. They were
    /// written inline in the view (F1, K14); values unchanged. Each passes on
    /// `darkCard` (9–13 : 1).
    static let darkCard = Color(light: 0x10161A, dark: 0x1B252B)
    static let darkCardGain = Color(light: 0x6FD39A, dark: 0x6FD39A)
    static let darkCardLoss = Color(light: 0xFF9B9B, dark: 0xFF9B9B)
    static let darkCardQuiet = Color(light: 0xB8C0C8, dark: 0xB8C0C8)
    static let darkCardInk = Color(light: 0xD6DBE0, dark: 0xD6DBE0)
    static let darkCardNeutral = Color(light: 0xE3E8EC, dark: 0xE3E8EC)

    // Older names, kept so screens that have not been restyled still compile.
    static var groupedBackground: Color { .canvas }
    static var cardBackground: Color { .surface }
}

extension ShapeStyle where Self == Color {
    static var brand: Color { Color.brand }
    static var brandFill: Color { Color.brandFill }
    static var gain: Color { Color.gain }
    static var loss: Color { Color.loss }
    static var caution: Color { Color.caution }
    static var inkSecondary: Color { Color.inkSecondary }
}

extension Double {
    /// Gain colour when up, loss colour when down, secondary when flat.
    var changeColor: Color { self > 0 ? .gain : self < 0 ? .loss : .inkSecondary }

    /// The colour of a change as it is shown at `decimals` places: a value
    /// that rounds to zero is flat (F1, P-b).
    func changeColor(shownTo decimals: Int) -> Color {
        switch PercentText.direction(self, decimals: decimals) {
        case .up: .gain
        case .down: .loss
        case .flat: .inkSecondary
        }
    }
}

extension ScoreStatus {
    var color: Color {
        switch self {
        case .strong: .gain
        case .neutral: .caution
        case .weak: .loss
        }
    }

    var label: String { rawValue.capitalized }
}

enum Metrics {
    static let cardRadius: CGFloat = 18
    static let tileRadius: CGFloat = 12
    /// Buttons and the range track's chips.
    static let controlRadius: CGFloat = 14
    /// Small marks: a treemap tile, a weekly square.
    static let chipRadius: CGFloat = 8
    /// The least a tappable thing measures, either way (F1, T1).
    static let minTouch: CGFloat = 44
    static let cardPadding: CGFloat = 16
    static let screenPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 14
}

extension Font {
    /// Small capitals above a headline: a date, a category.
    static let eyebrow = Font.caption2.weight(.semibold)
    /// The one number a screen is about. Fixed size: kept for screens outside
    /// the polish pass; in-scope screens use `heroFont()`, which follows the
    /// text size (F1, K6).
    static let hero = Font.system(size: 40, weight: .bold).monospacedDigit()
}

private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let monospacedDigits: Bool

    init(size: CGFloat, weight: Font.Weight, monospacedDigits: Bool, style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.monospacedDigits = monospacedDigits
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: size, weight: weight)
        return content.font(monospacedDigits ? font.monospacedDigit() : font)
    }
}

/// The hero number at 40 pt by default, scaled with the reader's text size
/// the way the large title is.
private struct HeroFont: ViewModifier {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 40

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: .bold).monospacedDigit())
            // A number never breaks across lines; at the largest sizes it
            // shrinks to fit its line instead.
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

extension View {
    /// Uppercase, tracked, secondary — the byline treatment for dates and
    /// categories, which stay legible rather than buried.
    func eyebrowStyle() -> some View {
        font(.eyebrow).tracking(0.8).textCase(.uppercase).foregroundStyle(.inkSecondary)
    }

    /// A fixed design size that still follows the reader's text size, scaled
    /// the way `style` is (F1, K6).
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle, monospacedDigits: Bool = false) -> some View {
        modifier(ScaledFont(size: size, weight: weight, monospacedDigits: monospacedDigits, style: style))
    }

    /// A small control's tap area grown to at least 44 × 44 pt around it,
    /// without taking layout space, so a header keeps its one line (F1, T1).
    func touchTarget(width: CGFloat, height: CGFloat) -> some View {
        let dx = max(0, (Metrics.minTouch - width) / 2), dy = max(0, (Metrics.minTouch - height) / 2)
        return contentShape(Rectangle().inset(by: -max(dx, dy)))
    }

    /// The one number a screen is about, scaled with the text size.
    func heroFont() -> some View { modifier(HeroFont()) }

    /// A section header as a byline: small capitals, tracked, in the secondary
    /// ink (Ledger, F4). Buttons inside the header keep their own look.
    func sectionByline() -> some View {
        font(.eyebrow).tracking(0.8).textCase(.uppercase).foregroundStyle(.inkSecondary)
    }

    /// A button inside a byline header: its own case and spacing.
    func headerAction() -> some View {
        font(.body).textCase(nil).tracking(0)
    }

    /// The app's page background behind a scrolling screen or a list.
    func screenBackground() -> some View {
        scrollContentBackground(.hidden).background(Color.canvas.ignoresSafeArea())
    }
}

// MARK: - Motion

/// `withAnimation`, except when the reader has asked for less motion: then the
/// change happens at once (F1, K11).
@MainActor
func withMotion<Result>(_ reduce: Bool, _ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    reduce ? try body() : try withAnimation(animation, body)
}
