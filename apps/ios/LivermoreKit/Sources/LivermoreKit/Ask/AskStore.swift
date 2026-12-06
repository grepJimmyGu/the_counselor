import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

public typealias AskAnswer = Components.Schemas.AskAnswer
public typealias AskStatus = Components.Schemas.AskStatusView
public typealias AskUsedItem = Components.Schemas.UsedItem
public typealias AskClosesPicture = Components.Schemas.ClosesPicture
public typealias AskSectorPicture = Components.Schemas.SectorFlowPicture

/// The Ask routes (revamp D1), signed in.
public struct AskService: Sendable {
    let client: Client

    public init(client: Client) {
        self.client = client
    }

    public func status() async throws(APIFailure) -> AskStatus {
        let output = try await APIFailure.perform { try await client.askStatusApiAskStatusGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    /// Sends the question and, when there is one, the symbol: nothing else.
    public func ask(_ question: String, symbol: String?) async throws(APIFailure) -> AskAnswer {
        let output = try await APIFailure.perform {
            try await client.askApiAskPost(body: .json(.init(question: question, symbol: symbol)))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .unprocessableContent:
            throw .rejected("Questions can be up to \(Ask.maxLength) characters.")
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

public enum Ask {
    /// The server refuses longer questions.
    public static let maxLength = 500
    /// Starting questions shown before the first one.
    public static let starters = 3

    /// "What's going on with MSFT?" for the first symbols in Today's tile order.
    public static func starterQuestions(from tiles: [String]) -> [(question: String, symbol: String)] {
        var seen: [String] = []
        for symbol in tiles where !seen.contains(symbol) {
            seen.append(symbol)
            if seen.count == starters { break }
        }
        return seen.map { ("What's going on with \($0)?", $0) }
    }

    /// The line shown before the first question, from the status route.
    public static func privacyLine(providerHost: String?) -> String {
        let host = providerHost.flatMap { $0.isEmpty ? nil : $0 } ?? "the model provider"
        return "Your question is sent to \(host) to write the answer. Nothing else about you is sent. "
            + "Nothing is kept on this phone after you close the app."
    }
}

/// What the Ask bar says before anything is typed.
public enum AskBarState: Equatable, Sendable {
    case signedOut
    case loading
    case off
    case noModel
    /// Every question for the last 24 hours is used; more from `resetsAt`.
    case used(resetsAt: Date?)
    case ready(left: Int)
    case unknown
}

/// One question and what came back.
public struct AskExchange: Identifiable, Sendable {
    public let id = UUID()
    public let question: String
    public let symbol: String?
    public var answer: AskAnswer?
    public var failure: APIFailure?
    public var isWaiting: Bool { answer == nil && failure == nil }
}

/// Ask's status and this visit's questions and answers, in memory only.
@MainActor
@Observable
public final class AskStore {
    public private(set) var status: AskStatus?
    public private(set) var statusFailed = false
    public private(set) var exchanges: [AskExchange] = []

    private let service: AskService

    init(service: AskService) {
        self.service = service
    }

    public var isAsking: Bool { exchanges.last?.isWaiting == true }

    public func barState(signedIn: Bool) -> AskBarState {
        guard signedIn else { return .signedOut }
        guard let status else { return statusFailed ? .unknown : .loading }
        if !status.enabled { return .off }
        if !status.modelConfigured { return .noModel }
        if status.questionsLeft <= 0 { return .used(resetsAt: status.resetsAt) }
        return .ready(left: status.questionsLeft)
    }

    public func refreshStatus() async {
        do throws(APIFailure) {
            status = try await service.status()
            statusFailed = false
        } catch {
            statusFailed = status == nil
        }
    }

    /// Asks, keeping the exchange; the bar's count follows every reply.
    public func ask(_ question: String, symbol: String? = nil) async {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= Ask.maxLength, !isAsking else { return }
        exchanges.append(AskExchange(question: text, symbol: symbol))
        let index = exchanges.count - 1
        do throws(APIFailure) {
            let answer = try await service.ask(text, symbol: symbol)
            exchanges[index].answer = answer
            follow(answer)
        } catch {
            exchanges[index].failure = error
        }
    }

    /// Asks the same question again in place of a failed exchange.
    public func retry(_ exchange: AskExchange) async {
        guard let i = exchanges.firstIndex(where: { $0.id == exchange.id }), !isAsking else { return }
        exchanges.remove(at: i)
        await ask(exchange.question, symbol: exchange.symbol)
    }

    public func reset() {
        status = nil
        statusFailed = false
        exchanges = []
    }

    /// Every reply carries the count and the reset time, and the switches
    /// it found; the bar shows them at once.
    private func follow(_ answer: AskAnswer) {
        guard var status else { return }
        switch answer.status {
        case .turnedOff: status.enabled = false
        case .noModel: status.modelConfigured = false
        case .dailyCap where answer.questionsLeft == 0:
            status.questionsLeft = 0
            status.resetsAt = answer.resetsAt ?? status.resetsAt
        default:
            if let left = answer.questionsLeft {
                status.questionsLeft = left
                if let resets = answer.resetsAt { status.resetsAt = resets }
            }
        }
        self.status = status
    }
}

extension AskAnswer {
    /// The picture, whichever kind it is.
    public var closes: AskClosesPicture? { picture?.value1 }
    public var sectorFlow: AskSectorPicture? { picture?.value2 }
    /// The paragraph, only when the answer passed its checks.
    public var shownParagraph: String? { status == .answered ? paragraph : nil }
}

extension APIFailure {
    /// A failure another try can fix: the network, a server error.
    public var isRetryable: Bool {
        switch self {
        case .network, .server, .unavailable, .unreadable: true
        default: false
        }
    }
}
