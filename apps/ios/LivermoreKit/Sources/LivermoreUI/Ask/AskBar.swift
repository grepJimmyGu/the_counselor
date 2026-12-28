import LivermoreKit
import SwiftUI

/// Pushed onto a stack to open Ask: about one stock, or (nil) the user's own.
struct AskRoute: Hashable {
    var symbol: String? = nil
    /// Prepared questions to open at once: from a card's "unusual" mark.
    var open: [PreparedQuestion] = []
}

/// The first row of Today (revamp D2). It says what Ask can do right now
/// before anything is typed: signed out, switched off, no model, no questions
/// left until a time, or how many are left.
///
/// Slice L1b: it opens Ask in every state but the first moment's check. The
/// prepared questions answered from Livermore's own figures work signed out,
/// switched off and with the day's questions used; only typing needs more.
struct AskBar: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    let open: () -> Void

    var body: some View {
        let state = session.ask.barState(signedIn: session.isSignedIn)
        Button {
            if state != .loading { open() }
        } label: {
            // At accessibility sizes the count goes under the words, which
            // then wrap in full instead of ending "Ask abo…" (F1).
            let stacked = typeSize.isAccessibilitySize
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Image(systemName: icon(state))
                    .foregroundStyle(active(state) ? Color.brand : Color.inkSecondary)
                Text(title(state))
                    .font(.subheadline)
                    .foregroundStyle(active(state) ? Color.primary : Color.inkSecondary)
                    .lineLimit(stacked ? nil : 2)
                    .fixedSize(horizontal: false, vertical: stacked)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if case .ready(let left) = state {
                    Text("\(left) left today")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.inkSecondary)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!tappable(state))
        .accessibilityIdentifier("ask-bar")
    }

    private func tappable(_ state: AskBarState) -> Bool { state != .loading }

    /// Every state opens Ask now; only the first moment's check is greyed.
    private func active(_ state: AskBarState) -> Bool { state != .loading }

    private func icon(_ state: AskBarState) -> String { "sparkle.magnifyingglass" }

    func title(_ state: AskBarState) -> String {
        Self.title(state)
    }

    static func title(_ state: AskBarState) -> String {
        switch state {
        case .signedOut: "Ask about your stocks. Sign in to type a question"
        case .loading: "Ask about a stock or the market"
        case .off: "Ask about your stocks. Typed questions aren't on yet"
        case .noModel: "Ask about your stocks. Typed questions have no model"
        case .used(let resetsAt): "Ask about your stocks. Type again after \(AskTime.short(resetsAt))"
        case .ready: "Ask about a stock or the market"
        case .unknown: "Ask about your stocks. Couldn't check typed questions"
        }
    }
}

enum AskTime {
    /// "3:14 PM", or "Sat 3:14 PM" when it is not today.
    static func short(_ date: Date?) -> String {
        guard let date else { return "a while" }
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// "Dec 4" from "2026-12-04" or "2026-12-04T13:05:00".
    static func day(_ iso: String?) -> String? {
        guard let iso, iso.count >= 10 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: String(iso.prefix(10))) else { return nil }
        let out = DateFormatter()
        out.timeZone = TimeZone(identifier: "UTC")
        out.dateFormat = "MMM d"
        return out.string(from: date)
    }
}
