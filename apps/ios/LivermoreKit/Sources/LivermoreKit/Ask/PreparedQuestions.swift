import Foundation

// Slice L, L1b (Jimmy, 2026-12-28): Ask leads with prepared questions about
// one stock, so the user is not left to ask whatever comes to mind. Three are
// answered by Livermore's own computed findings, with no language model: they
// are instant, never count against the daily questions, and work while Ask
// is switched off or the day's questions are used. The fourth goes to Ask.

/// A question Ask offers about one stock before anything is typed.
public enum PreparedQuestion: String, CaseIterable, Identifiable, Sendable {
    /// The filings finding (`/api/company/{s}/filings`).
    case filing
    /// The indicator scan (`/api/company/{s}/signal-scan`).
    case price
    /// The classic rules (L5), all run at once, beside holding; each row the
    /// rule-test screen can run opens it.
    case rule
    /// Today's move, from the news and the day's prices: asked of the model.
    case move

    public var id: String { rawValue }

    public func question(_ symbol: String) -> String {
        switch self {
        case .filing: "What is unusual in \(symbol)'s latest filing?"
        case .price: "Is \(symbol)'s price doing anything unusual?"
        case .rule: "Would a simple rule have beaten holding \(symbol)?"
        case .move: "Why did \(symbol) move today?"
        }
    }

    /// Where the answer comes from, in one line under the question.
    public var source: String {
        switch self {
        case .filing: "Its latest quarter against its last eight. Livermore's own figures. Doesn't use one of your questions."
        case .price: "Its indicators at the last close against its own history. Livermore's own figures. Doesn't use one of your questions."
        case .rule: "Published rules over its stored prices, beside holding it. Livermore's own figures. Doesn't use one of your questions."
        case .move: "From today's news and the day's move. Uses one of your questions."
        }
    }

    /// Answered from Livermore's own figures, with no language model.
    public var isComputed: Bool { self != .move }
}
