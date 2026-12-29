import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Slice M3: what a collapsed answer shows, from the routes' own answers (the
// demo's real SEC and scan fixtures), and which follow-ups it offers.

private func demo<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/LivermoreKit/Demo/\(name).json")
    // Dates as the API client reads them: ISO 8601, with or without fractions.
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { d in
        let text = try d.singleValueContainer().decode(String.self)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = f.date(from: text) { return date }
        f.formatOptions = [.withInternetDateTime]
        if let date = f.date(from: text) { return date }
        throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: text))
    }
    return try decoder.decode(T.self, from: Data(contentsOf: sources))
}

@Suite("Answer hooks (M3)")
struct AnswerHookTests {
    @Test("the filing: the lead's own sentence and its filing date; follow-ups for figures and the filing")
    func filingLead() throws {
        let a = try demo("filings-nvda", as: FilingAnalysis.self)
        let hook = try #require(AnswerHooks.filing(a))
        #expect(hook.headline == a.lead?.sentence)
        #expect(hook.dateLine == "10-Q filed Dec 9, 2026 · Q3 FY2027, quarter ended Oct 25, 2026")
        let follow = AnswerHooks.filingFollowUps(a, symbol: "NVDA")
        #expect(follow.first == .ask("How have NVDA's main figures moved?"))
        #expect(follow.contains { if case .openFiling = $0 { return true }; return false })
    }

    @Test("a filing with nothing unusual says so with its quarter")
    func filingNothing() throws {
        let a = try demo("filings-cost", as: FilingAnalysis.self)
        let hook = try #require(AnswerHooks.filing(a))
        #expect(hook.headline == "Nothing unusual in \(a.latest.label).")
        #expect(hook.dateLine?.contains("filed") == true)
    }

    @Test("the price: the top reading's sentence and its close; nothing unusual, in the plan's words")
    func price() throws {
        let busy = try demo("signal-scan-ibm", as: SignalScan.self)
        let hook = try #require(AnswerHooks.price(busy))
        #expect(hook.headline == busy.items?.first?.sentence)
        #expect(hook.dateLine == "As of the close on Dec 15, 2026")
        #expect(AnswerHooks.priceFollowUps(busy, symbol: "IBM") == [.howRare, .ask("Where is IBM against its averages?")])

        let quiet = try demo("signal-scan-ibm-quiet", as: SignalScan.self)
        #expect(AnswerHooks.price(quiet) == AnswerHook(headline: "Nothing unusual at the close.", dateLine: "As of the close on Dec 24, 2026"))
        #expect(AnswerHooks.priceFollowUps(quiet, symbol: "IBM") == [.ask("Where is IBM against its averages?")])

        let young = try demo("signal-scan-ibm-young", as: SignalScan.self)
        #expect(AnswerHooks.price(young)?.headline == young.message)
    }

    @Test("the rules table: the server's count line; see all five, change the numbers")
    func rules() throws {
        let v = try demo("classic-rules-nvda", as: ClassicRulesView.self)
        #expect(AnswerHooks.rules(v)?.headline == v.countLine)
        // The stored 18-month table offers periods: "Try another period" (M2b).
        #expect(AnswerHooks.rulesFollowUps(v) == [.seeAllRules(5), .anotherPeriod, .changeNumbers])
        // The older ten-year table names no periods: no period follow-up.
        let old = try demo("classic-rules-nvda-10y", as: ClassicRulesView.self)
        #expect(AnswerHooks.rulesFollowUps(old) == [.seeAllRules(5), .changeNumbers])
        #expect(FollowUp.seeAllRules(5).title == "See all five")
    }

    @Test("a model answer's headline is the server's (M1); without one, its first sentence")
    func modelHeadline() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        func answer(_ extra: String) throws -> AskAnswer {
            try decoder.decode(AskAnswer.self, from: Data(#"{"status":"answered","as_of":"2026-12-28T21:31:00Z","paragraph":"MSFT's free cash flow fell 12% from a year earlier. Revenue rose."\#(extra)}"#.utf8))
        }
        #expect(AnswerHooks.headline(try answer(#","headline":"Free cash flow fell for three quarters in a row.""#))
                == "Free cash flow fell for three quarters in a row.")
        #expect(AnswerHooks.headline(try answer("")) == "MSFT's free cash flow fell 12% from a year earlier.")
        #expect(AnswerHooks.answeredLine(try answer("")).hasPrefix("Answered Dec 28, 2026"))
    }

    @Test("under a model answer: two prepared questions not asked yet; today's move only while Ask can take it")
    func modelFollowUps() {
        #expect(AnswerHooks.modelFollowUps(symbol: "MSFT", notYetAsked: [.price, .rule, .move], canAsk: true)
                == [.prepared(.price, "MSFT"), .prepared(.rule, "MSFT")])
        #expect(AnswerHooks.modelFollowUps(symbol: "MSFT", notYetAsked: [.rule, .move], canAsk: false)
                == [.prepared(.rule, "MSFT")])
        #expect(FollowUp.prepared(.move, "MSFT").usesQuestion && !FollowUp.prepared(.filing, "MSFT").usesQuestion)
        #expect(FollowUp.anotherPeriod.title == "Try another period")
    }

    @Test("an earlier answer folds to its first sentence, not cut inside a number")
    func firstSentence() {
        #expect(AnswerHooks.firstSentence("NVDA fell 2.4% on Dec 4. Reuters reported a deal.") == "NVDA fell 2.4% on Dec 4.")
        #expect(AnswerHooks.firstSentence("One sentence only") == "One sentence only")
    }

    @Test("only a question for Ask is marked as using one of the user's questions")
    func usesQuestion() {
        #expect(FollowUp.ask("x").usesQuestion)
        #expect(!FollowUp.howRare.usesQuestion && !FollowUp.changeNumbers.usesQuestion && !FollowUp.seeAllRules(5).usesQuestion)
    }
}
