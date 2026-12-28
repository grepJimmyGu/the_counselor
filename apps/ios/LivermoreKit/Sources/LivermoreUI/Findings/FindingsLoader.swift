import LivermoreKit
import SwiftUI

/// Reads the two computed findings for a stock, once a session each: the
/// filings finding (K1) and the indicator scan (K4). The stock page (whose
/// Financials still read the filings) and Ask's
/// prepared questions (Slice L, L1b) share these, and the session's caches,
/// so a stock opened in one is not read again in the other. Neither calls the
/// language model or counts against Ask's questions.
@MainActor
enum FindingsLoader {
    static func filings(_ session: AppSession, _ symbol: String) async -> FilingsState {
        if let recent = session.recentFilings.value(for: symbol) { return .loaded(recent) }
        do throws(ResearchError) {
            let analysis = try await session.research.filings(symbol)
            session.recentFilings.store(analysis, for: symbol)
            return .loaded(analysis)
        } catch {
            // The backend explains a company it cannot read (a foreign filer,
            // one the SEC does not list); anything else is just "not now".
            if case .unavailable(let reason) = error, !reason.isEmpty, reason != "Not Found" {
                return .unavailable(reason)
            }
            return .unavailable(nil)
        }
    }

    static func signalScan(_ session: AppSession, _ symbol: String) async -> SignalScanState {
        if let recent = session.recentSignalScans.value(for: symbol) { return .loaded(recent) }
        do throws(ResearchError) {
            let scan = try await session.research.signalScan(symbol)
            session.recentSignalScans.store(scan, for: symbol)
            return .loaded(scan)
        } catch {
            return .unavailable
        }
    }
}
