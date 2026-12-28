import Foundation
import Testing

@testable import LivermoreKit

// Revamp D2: the Ask screen. The routes are D1's; these check what the app
// sends, how it reads every status, and what the bar says before typing.

@MainActor
@Suite("Ask (D2)")
struct AskTests {
    static let status = """
    {"enabled":true,"model_configured":true,"daily_cap":20,"questions_left":17,
     "resets_at":"2026-12-07T15:00:00Z","provider_host":"api.example.test"}
    """

    static let answered = """
    {"status":"answered","as_of":"2026-12-06T12:00:00Z","symbol":"AAPL","other_symbols":["NVDA"],
     "paragraph":"Reuters reported on Dec 4 that Apple signed a deal. AAPL closed at $229.00 on Dec 4, up 0.44%.",
     "used":[{"id":"n1","kind":"news","label":"Apple signs a deal","source":"Reuters","date":"2026-12-04T13:05:00",
              "url":"https://news.test/1","shown_as_picture":false},
             {"id":"m1","kind":"move","label":"AAPL today's move against a normal day","date":"2026-12-04",
              "shown_as_picture":false},
             {"id":"c1","kind":"closes","label":"AAPL daily closes, last 2 sessions","date":"2026-12-04",
              "shown_as_picture":true}],
     "picture":{"kind":"closes","symbol":"AAPL","points":[{"date":"2026-12-03","close":228.0},{"date":"2026-12-04","close":229.0}]},
     "questions_left":16,"resets_at":"2026-12-07T15:00:00Z"}
    """

    private func session(status: String = AskTests.status, answer: String = AskTests.answered,
                         answerStatus: Int = 200) -> (AppSession, MockTransport) {
        let transport = MockTransport()
        transport.stub("ask_status_api_ask_status_get", .json(status: 200, status))
        transport.stub("ask_api_ask_post", .json(status: answerStatus, answer))
        let s = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(DemoData.session),
                           transport: transport)
        return (s, transport)
    }

    // MARK: Sources this build does not know (Slice M3)

    @Test("REGRESSION: an answer citing a kind of source this build does not know still shows")
    func unknownUsedKind() async throws {
        // M1 adds `figures` and `indicators`. With `kind` a closed enum, one
        // unknown value failed the whole answer on every older build.
        let answer = #"{"status":"answered","as_of":"2026-12-28T20:00:00Z","symbol":"MSFT","paragraph":"Free cash flow fell.","used":[{"id":"q1","kind":"figures","label":"MSFT's reported figures, 12 quarters to Sep 30, 2026"},{"id":"n1","kind":"news","label":"A headline","source":"Reuters"}],"questions_left":15}"#
        let (s, _) = session(answer: answer)
        await s.ask.ask("Is MSFT free cash flow declining?", symbol: "MSFT")
        let got = try #require(s.ask.exchanges.last?.answer)
        #expect(got.used?.map(\.kind) == ["figures", "news"])
        #expect(s.ask.exchanges.last?.failure == nil)
    }

    // MARK: What is sent

    @Test("the request carries the question and the symbol, and nothing about the user")
    func requestCarriesNothingAboutTheUser() async throws {
        let (s, transport) = session()
        await s.ask.ask("What's going on with MSFT?", symbol: "MSFT")
        let sent = try #require(transport.requests.first { $0.operationID == "ask_api_ask_post" })
        let body = try #require(JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? [String: Any])
        #expect(Set(body.keys) == ["question", "symbol"])
        #expect(body["question"] as? String == "What's going on with MSFT?" && body["symbol"] as? String == "MSFT")
        for personal in [DemoData.session.email, DemoData.session.userID, DemoData.session.displayName ?? "-"] {
            #expect(!sent.body.contains(personal))
        }
        await s.ask.ask("How did the market do?")
        let second = try #require(transport.requests.last { $0.operationID == "ask_api_ask_post" })
        let body2 = try #require(JSONSerialization.jsonObject(with: Data(second.body.utf8)) as? [String: Any])
        #expect(Set(body2.keys).isSubset(of: ["question", "symbol"]) && body2["symbol"] == nil)
    }

    @Test("signed out, the bar asks to sign in and nothing is called")
    func signedOut() async {
        let transport = MockTransport()
        let s = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(nil), transport: transport)
        #expect(s.ask.barState(signedIn: s.isSignedIn) == .signedOut)
        #expect(transport.requests.isEmpty)
    }

    // MARK: The bar

    @Test("the bar says what Ask can do before anything is typed")
    func barStates() async {
        let (s, _) = session()
        #expect(s.ask.barState(signedIn: true) == .loading)
        await s.ask.refreshStatus()
        #expect(s.ask.barState(signedIn: true) == .ready(left: 17))

        let (off, _) = session(status: Self.status.replacingOccurrences(of: "\"enabled\":true", with: "\"enabled\":false"))
        await off.ask.refreshStatus()
        #expect(off.ask.barState(signedIn: true) == .off)

        let (noModel, _) = session(status: Self.status.replacingOccurrences(of: "\"model_configured\":true", with: "\"model_configured\":false"))
        await noModel.ask.refreshStatus()
        #expect(noModel.ask.barState(signedIn: true) == .noModel)

        let (used, _) = session(status: Self.status.replacingOccurrences(of: "\"questions_left\":17", with: "\"questions_left\":0"))
        await used.ask.refreshStatus()
        guard case .used(let resets) = used.ask.barState(signedIn: true) else { Issue.record("not used"); return }
        #expect(resets == ISO8601DateFormatter().date(from: "2026-12-07T15:00:00Z"))

        let failing = MockTransport()
        failing.stub("ask_status_api_ask_status_get", .failure)
        let down = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(DemoData.session), transport: failing)
        await down.ask.refreshStatus()
        #expect(down.ask.barState(signedIn: true) == .unknown)
    }

    @Test("every answer moves the count, and the last question turns the bar at once")
    func countFollowsAnswers() async {
        let (s, _) = session()
        await s.ask.refreshStatus()
        await s.ask.ask("What's going on with AAPL?")
        #expect(s.ask.barState(signedIn: true) == .ready(left: 16))

        let last = Self.answered.replacingOccurrences(of: "\"questions_left\":16", with: "\"questions_left\":0")
        let (t, _) = session(answer: last)
        await t.ask.refreshStatus()
        await t.ask.ask("What's going on with AAPL?")
        #expect(t.ask.barState(signedIn: true) == .used(resetsAt: ISO8601DateFormatter().date(from: "2026-12-07T15:00:00Z")))

        let off = #"{"status":"turned_off","as_of":"2026-12-06T12:00:00Z","message":"Ask isn't switched on yet."}"#
        let (u, _) = session(answer: off)
        await u.ask.refreshStatus()
        await u.ask.ask("Anything?")
        #expect(u.ask.barState(signedIn: true) == .off)
    }

    // MARK: Reading the answer

    @Test("an answer decodes with its picture and what it used, in order")
    func decodesAnswered() async throws {
        let (s, _) = session()
        await s.ask.ask("What's going on with AAPL?")
        let answer = try #require(s.ask.exchanges.first?.answer)
        #expect(answer.status == .answered && answer.symbol == "AAPL" && answer.otherSymbols == ["NVDA"])
        #expect(answer.used?.map(\.id) == ["n1", "m1", "c1"])
        #expect(answer.used?.last?.shownAsPicture == true && answer.used?.first?.url == "https://news.test/1")
        #expect(answer.closes?.points.count == 2 && answer.sectorFlow == nil)
        #expect(answer.shownParagraph?.hasPrefix("Reuters reported") == true)
    }

    @Test("a sector answer's picture is five weekly values")
    func decodesSectorPicture() async throws {
        let sector = """
        {"status":"answered","as_of":"2026-12-06T12:00:00Z","sector":"XLK","paragraph":"Money left tech.","used":[],
         "picture":{"kind":"sector_flow","etf":"XLK","return_5d":-0.0376,"weeks":[
           {"week_ending":"2026-11-06","cmf":0.1},{"week_ending":"2026-11-13","cmf":0.05},{"week_ending":"2026-11-20","cmf":-0.1},
           {"week_ending":"2026-11-27","cmf":-0.2},{"week_ending":"2026-12-04","cmf":null}]},"questions_left":15}
        """
        let (s, _) = session(answer: sector)
        await s.ask.ask("What is happening in tech?")
        let answer = try #require(s.ask.exchanges.first?.answer)
        #expect(answer.sectorFlow?.weeks.count == 5 && answer.closes == nil && answer.sector == "XLK")
    }

    @Test("every status decodes, and only an answered one shows its paragraph",
          arguments: ["answered", "nothing_found", "no_model", "turned_off", "daily_cap", "busy", "provider_failed", "rejected"])
    func everyStatus(_ status: String) async throws {
        let body = #"{"status":"\#(status)","as_of":"2026-12-06T12:00:00Z","paragraph":"Never shown unless answered.","questions_left":3}"#
        let (s, _) = session(answer: body)
        await s.ask.ask("Anything?")
        let answer = try #require(s.ask.exchanges.first?.answer)
        #expect(answer.status.rawValue == status)
        #expect((answer.shownParagraph != nil) == (status == "answered"))
    }

    @Test("a question the server refuses for its length is a plain failure, not retried")
    func tooLong() async {
        let (s, _) = session(answer: #"{"detail":[]}"#, answerStatus: 422)
        await s.ask.ask("Why?")
        guard case .rejected(let reason) = s.ask.exchanges.first?.failure else { Issue.record("not rejected"); return }
        #expect(reason.contains("500"))
        #expect(s.ask.exchanges.first?.failure?.isRetryable == false)
    }

    @Test("the app never sends a question over the limit")
    func lengthLimit() async {
        let (s, transport) = session()
        await s.ask.ask(String(repeating: "x", count: Ask.maxLength + 1))
        #expect(transport.requests.isEmpty && s.ask.exchanges.isEmpty)
    }

    @Test("Try again sends the same question and symbol again")
    func retry() async throws {
        let transport = MockTransport()
        transport.stub("ask_api_ask_post", .failure)
        let s = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(DemoData.session), transport: transport)
        await s.ask.ask("What's going on with NVDA?", symbol: "NVDA")
        let failed = try #require(s.ask.exchanges.first)
        #expect(failed.failure == .network)
        transport.stub("ask_api_ask_post", .json(status: 200, Self.answered))
        await s.ask.retry(failed)
        #expect(s.ask.exchanges.count == 1 && s.ask.exchanges.first?.answer?.status == .answered)
        let bodies = transport.requests.filter { $0.operationID == "ask_api_ask_post" }.map(\.body)
        #expect(bodies.count == 2 && bodies[0] == bodies[1])
    }

    @Test("nothing is kept after signing out")
    func signOutClears() async {
        let (s, _) = session()
        await s.ask.refreshStatus()
        await s.ask.ask("What's going on with AAPL?")
        s.signOut()
        #expect(s.ask.exchanges.isEmpty && s.ask.status == nil)
    }

    // MARK: Starting questions and the privacy line

    // Slice L1b replaced the three "What's going on with {S}?" starting
    // questions (and their test) with four prepared questions about one stock.

    @Test("four prepared questions about one stock; only today's move goes to the model")
    func prepared() {
        #expect(PreparedQuestion.allCases.map { $0.question("NVDA") } == [
            "What is unusual in NVDA's latest filing?",
            "Is NVDA's price doing anything unusual?",
            "Would a simple rule have beaten holding NVDA?",
            "Why did NVDA move today?",
        ])
        #expect(PreparedQuestion.allCases.filter { !$0.isComputed } == [.move])
        #expect(PreparedQuestion.move.source.contains("Uses one of your questions"))
        // L1b part 2: "not counted" was unclear; it now says what it means.
        for q in PreparedQuestion.allCases where q.isComputed {
            #expect(q.source.hasSuffix("Livermore's own figures. Doesn't use one of your questions."))
        }
    }

    @Test("no prepared question or its line recommends or predicts")
    func preparedWording() {
        let words = ["buy", "sell", "should", "will ", "forecast", "predict", "expect", "target", "recommend"]
        for q in PreparedQuestion.allCases {
            let text = (q.question("NVDA") + " " + q.source).lowercased()
            for word in words { #expect(!text.contains(word), "\(q) says \(word)") }
        }
    }

    @Test("the privacy line names the host the status route gives, not a hard-coded one")
    func privacyLine() async throws {
        let (s, _) = session()
        await s.ask.refreshStatus()
        let line = Ask.privacyLine(providerHost: s.ask.status?.providerHost)
        #expect(line.contains("api.example.test") && !line.contains("OpenAI"))
        #expect(line.contains("Nothing else about you is sent"))
        #expect(Ask.privacyLine(providerHost: nil).contains("the model provider"))
    }

    // MARK: The sample account behaves as the real route does

    @Test("the sample account answers as the real route would, and sends nothing")
    func sampleAccount() async throws {
        let s = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(DemoData.session),
                           transport: DemoTransport())
        await s.ask.refreshStatus()
        #expect(s.ask.barState(signedIn: true) == .ready(left: 17))

        await s.ask.ask("What's going on with NVDA and AMD?")
        let symbol = try #require(s.ask.exchanges.last?.answer)
        #expect(symbol.status == .answered && symbol.symbol == "NVDA" && symbol.otherSymbols == ["AMD"])
        #expect(symbol.closes?.points.count == 30 && symbol.used?.contains { $0.kind == "news" } == true)  // kind is a plain string since M3

        // "Buy" is described, never refused for the word alone.
        await s.ask.ask("Should I buy AAPL?")
        let buy = try #require(s.ask.exchanges.last?.answer)
        #expect(buy.status == .answered)
        #expect(buy.shownParagraph?.hasPrefix("Livermore doesn't say whether to buy.") == true)

        await s.ask.ask("How did the market do?")
        let market = try #require(s.ask.exchanges.last?.answer)
        #expect(market.status == .answered && market.symbol == nil && market.picture == nil)

        await s.ask.ask("What is happening in tech?")
        #expect(s.ask.exchanges.last?.answer?.sectorFlow?.weeks.count == 5)

        await s.ask.ask("What about $ZZZZ?")
        #expect(s.ask.exchanges.last?.answer?.status == .nothingFound)
        // Four answered questions counted; nothing found did not.
        #expect(s.ask.barState(signedIn: true) == .ready(left: 13))
    }
}
