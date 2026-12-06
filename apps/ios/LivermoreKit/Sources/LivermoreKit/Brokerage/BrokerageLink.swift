import Foundation
import Observation

/// The user's brokerage link as the app last saw it: whether there is one,
/// which accounts, what they hold. Shared so the Actions tab, a strategy page
/// and an order ticket agree.
@MainActor
@Observable
public final class BrokerageLink {
    /// nil until the first load finishes.
    public private(set) var status: BrokerageStatus?
    public private(set) var accounts: [BrokerAccount] = []
    public private(set) var holdings: [BrokerHolding] = []
    /// The accounts' value, read with the accounts (revamp A2b). Nil until
    /// read, or when the read failed (`accountValueFailed`).
    public private(set) var accountValue: AccountValueReading?
    /// The value read failed while the rest of the link loaded. Kept apart
    /// from `failure`: a missing value takes away sizing, not the link.
    public private(set) var accountValueFailed = false
    public private(set) var failure: APIFailure?
    public private(set) var loadedAt: Date?
    public private(set) var isLoading = false

    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)?
    private let service: BrokerageService

    init(service: BrokerageService) {
        self.service = service
    }

    public var isLinked: Bool { status?.isLinked == true }
    public var canTrade: Bool { status?.canTrade == true }

    /// What the trade screen sizes against.
    public var tradeSizing: TradeSizing {
        // Nothing read yet, and nothing failed: say so rather than "no
        // broker linked", which would be a guess.
        if loadedAt == nil, failure == nil { return .loading }
        return TradeSizing(isLinked: isLinked, reading: accountValue, failed: accountValueFailed)
    }

    public func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do throws(APIFailure) {
            let status = try await service.status()
            self.status = status
            failure = nil
            guard status.isLinked else {
                accounts = []
                holdings = []
                accountValue = nil
                accountValueFailed = false
                loadedAt = .now
                return
            }
            // Accounts and holdings are independent reads of the same link.
            async let accountRows = Result<[BrokerAccount], APIFailure>.capture { [service] () async throws(APIFailure) in
                try await service.accounts()
            }
            async let holdingRows = Result<[BrokerHolding], APIFailure>.capture { [service] () async throws(APIFailure) in
                try await service.holdings()
            }
            async let valueReading = Result<AccountValueReading, APIFailure>.capture { [service] () async throws(APIFailure) in
                try await service.accountValue()
            }
            switch (await accountRows, await holdingRows) {
            case (.success(let accounts), .success(let holdings)):
                self.accounts = accounts
                self.holdings = holdings
                loadedAt = .now
            case (.failure(let error), _), (_, .failure(let error)):
                failure = error
            }
            // Read once per load, not on every trade screen; its failure
            // costs the size only.
            switch await valueReading {
            case .success(let reading):
                accountValue = reading
                accountValueFailed = false
            case .failure:
                accountValue = nil
                accountValueFailed = true
            }
        } catch {
            if error == .notSignedIn { onSessionExpired?() }
            failure = error
        }
    }

    /// The user's holding of `symbol` at their broker, if any. With the same
    /// stock in two accounts, the larger holding — the one a sell would most
    /// plausibly come from; the ticket shows which account it is.
    public func holding(of symbol: String) -> BrokerHolding? {
        holdings
            .filter { $0.symbol.uppercased() == symbol.uppercased() && $0.cashEquivalent != true && $0.units > 0 }
            .max { $0.units < $1.units }
    }

    public func account(id: String) -> BrokerAccount? {
        accounts.first { $0.id == id }
    }

    func reset() {
        status = nil
        accounts = []
        holdings = []
        accountValue = nil
        accountValueFailed = false
        failure = nil
        loadedAt = nil
    }
}
