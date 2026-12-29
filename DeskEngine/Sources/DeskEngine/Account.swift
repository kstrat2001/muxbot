import Foundation

/// What's held of one coin.
public struct Holding: Codable, Equatable, Sendable {
    public internal(set) var size: Double
    public internal(set) var averagePrice: Double
    /// Fees and funding this position has paid and not yet earned back.
    public internal(set) var costs: Double

    public var paid: Double { size * averagePrice }
}

/// The simulated account. A buy doesn't take its price out of the balance,
/// since the desk may hold more than the account is worth; the balance
/// moves by gains and losses taken, fees and funding.
public struct Account: Codable, Equatable, Sendable {
    public let startingBalance: Double
    public private(set) var balance: Double
    public private(set) var holdings: [String: Holding] = [:]
    /// Gains and losses taken so far, before fees and funding.
    public private(set) var gainsTaken = 0.0
    public private(set) var feesPaid = 0.0
    public private(set) var fundingPaid = 0.0

    public init(startingBalance: Double) {
        self.startingBalance = startingBalance
        balance = startingBalance
    }

    /// The balance plus what's held at these prices. A coin with no price
    /// counts at what was paid.
    public func value(at prices: [String: Double]) -> Double {
        holdings.sorted { $0.key < $1.key }.reduce(balance) { total, entry in
            total + entry.value.size * ((prices[entry.key] ?? entry.value.averagePrice) - entry.value.averagePrice)
        }
    }

    /// How much of a coin counts against the caps: what was paid or what
    /// it's worth, whichever is more, so a fall never makes room to buy.
    public func held(_ coin: String, at price: Double?) -> Double {
        guard let holding = holdings[coin] else { return 0 }
        return max(holding.paid, holding.size * (price ?? 0))
    }

    public func held(at prices: [String: Double]) -> Double {
        holdings.keys.sorted().reduce(0) { $0 + held($1, at: prices[$1]) }
    }

    /// Returns the fee.
    mutating func buy(_ coin: String, size: Double, price: Double, feeRate: Double) -> Double {
        let fee = size * price * feeRate
        var holding = holdings[coin] ?? Holding(size: 0, averagePrice: 0, costs: 0)
        let paid = holding.paid + size * price
        holding.size += size
        holding.averagePrice = paid / holding.size
        holding.costs += fee
        holdings[coin] = holding
        balance -= fee
        feesPaid += fee
        return fee
    }

    /// Sells up to `size`. Returns what was sold, its gain before costs, and the fee.
    mutating func sell(_ coin: String, size: Double, price: Double, feeRate: Double) -> (size: Double, gain: Double, fee: Double)? {
        guard var holding = holdings[coin], size > 0 else { return nil }
        // A sliver left over by rounding goes with the rest.
        let sold = size >= holding.size * (1 - 1e-9) ? holding.size : size
        let gain = sold * (price - holding.averagePrice)
        let fee = sold * price * feeRate
        balance += gain - fee
        gainsTaken += gain
        feesPaid += fee
        if sold == holding.size {
            holdings[coin] = nil
        } else {
            holding.costs *= 1 - sold / holding.size
            holding.size -= sold
            holdings[coin] = holding
        }
        return (sold, gain, fee)
    }

    /// Funding on what's held: a positive rate is paid, a negative one received.
    mutating func payFunding(_ coin: String, rate: Double, price: Double) {
        guard var holding = holdings[coin], rate.isFinite else { return }
        let amount = holding.size * price * rate
        holding.costs += amount
        holdings[coin] = holding
        balance -= amount
        fundingPaid += amount
    }

    /// The account is worth nothing: everything is gone and stays gone.
    mutating func wipeOut() {
        holdings = [:]
        balance = 0
    }
}
