import Foundation

/// Everything a desk's rules depend on. There are no built-in values: each
/// is chosen by testing, and shares are fractions (0.01 is 1 percent).
public struct Settings: Codable, Equatable, Sendable {
    public enum AtLossLimit: String, Codable, Sendable {
        /// Stop buying; what's held is still sold at its gain.
        case hold
        /// Stop buying and sell everything on the next bar.
        case close
    }

    // Reading prices
    public var barMinutes: Int
    public var averageDays: Double
    public var rangeDays: Int

    // Choosing coins
    /// A coin must trade at least this much a day, in dollars.
    public var minimumDailyTraded: Double
    public var maximumCoins: Int

    // Buying
    /// How far below the moving average the first buy rests.
    public var firstBuyBelowAverage: Double
    /// The first buy, as a share of what one coin may hold.
    public var firstBuyShare: Double
    /// How far below the average paid the next buy waits, before widening.
    public var step: Double
    /// Widens the step by this times the coin's recent daily range.
    public var stepPerRange: Double
    /// Widens the step by this times the share of the coin's cap in use.
    public var stepPerHeld: Double
    /// The rise from the lowest price that counts as a turn upward.
    public var turnUp: Double
    /// A later buy, as a share of what's already held.
    public var laterBuyShare: Double

    // Selling
    /// The gain to sell at, after fees and funding.
    public var gain: Double
    /// 0 sells at the gain; more lets it run until it falls this much from its peak.
    public var turnDown: Double

    // Caps, as multiples of the account's value
    public var maximumPerCoin: Double
    public var maximumHeld: Double

    // Stuck positions
    /// The share of a coin's cap in use from which it can be trimmed.
    public var trimFromHeldShare: Double
    /// How far below the average paid the price must be to trim.
    public var trimBelowPaid: Double
    /// The share of the position one trim sells.
    public var trimShare: Double
    /// The most trims may lose in a day, as a share of the account's value.
    public var dailyTrimLoss: Double

    // The account
    /// The fall from the account's highest value that stops the buying.
    public var lossLimit: Double
    public var atLossLimit: AtLossLimit

    // Costs
    public var feeRate: Double
    public var slippage: Double
    /// Buys smaller than this, in dollars, are skipped.
    public var minimumOrder: Double

    public init(barMinutes: Int, averageDays: Double, rangeDays: Int, minimumDailyTraded: Double, maximumCoins: Int,
                firstBuyBelowAverage: Double, firstBuyShare: Double, step: Double, stepPerRange: Double,
                stepPerHeld: Double, turnUp: Double, laterBuyShare: Double, gain: Double, turnDown: Double,
                maximumPerCoin: Double, maximumHeld: Double, trimFromHeldShare: Double, trimBelowPaid: Double,
                trimShare: Double, dailyTrimLoss: Double, lossLimit: Double, atLossLimit: AtLossLimit,
                feeRate: Double, slippage: Double, minimumOrder: Double) {
        self.barMinutes = barMinutes
        self.averageDays = averageDays
        self.rangeDays = rangeDays
        self.minimumDailyTraded = minimumDailyTraded
        self.maximumCoins = maximumCoins
        self.firstBuyBelowAverage = firstBuyBelowAverage
        self.firstBuyShare = firstBuyShare
        self.step = step
        self.stepPerRange = stepPerRange
        self.stepPerHeld = stepPerHeld
        self.turnUp = turnUp
        self.laterBuyShare = laterBuyShare
        self.gain = gain
        self.turnDown = turnDown
        self.maximumPerCoin = maximumPerCoin
        self.maximumHeld = maximumHeld
        self.trimFromHeldShare = trimFromHeldShare
        self.trimBelowPaid = trimBelowPaid
        self.trimShare = trimShare
        self.dailyTrimLoss = dailyTrimLoss
        self.lossLimit = lossLimit
        self.atLossLimit = atLossLimit
        self.feeRate = feeRate
        self.slippage = slippage
        self.minimumOrder = minimumOrder
    }

    /// The names of the values that make no sense; empty when all do.
    public var problems: [String] {
        var bad: [String] = []
        func check(_ name: String, _ value: Double, _ range: ClosedRange<Double>, above low: Bool = false) {
            if !value.isFinite || !range.contains(value) || (low && value == range.lowerBound) { bad.append(name) }
        }
        if barMinutes < 1 || 1440 % barMinutes != 0 { bad.append("barMinutes") }
        check("averageDays", averageDays, 0...1000, above: true)
        if !(1...365).contains(rangeDays) { bad.append("rangeDays") }
        check("minimumDailyTraded", minimumDailyTraded, 0...Double.greatestFiniteMagnitude)
        if maximumCoins < 1 { bad.append("maximumCoins") }
        check("firstBuyBelowAverage", firstBuyBelowAverage, 0...0.9)
        check("firstBuyShare", firstBuyShare, 0...1, above: true)
        check("step", step, 0...0.9, above: true)
        check("stepPerRange", stepPerRange, 0...100)
        check("stepPerHeld", stepPerHeld, 0...100)
        check("turnUp", turnUp, 0...0.5)
        check("laterBuyShare", laterBuyShare, 0...10, above: true)
        check("gain", gain, 0...10, above: true)
        check("turnDown", turnDown, 0...0.5)
        check("maximumPerCoin", maximumPerCoin, 0...10, above: true)
        check("maximumHeld", maximumHeld, 0...10, above: true)
        check("trimFromHeldShare", trimFromHeldShare, 0...1)
        check("trimBelowPaid", trimBelowPaid, 0...1)
        check("trimShare", trimShare, 0...1)
        check("dailyTrimLoss", dailyTrimLoss, 0...1)
        check("lossLimit", lossLimit, 0...1, above: true)
        check("feeRate", feeRate, 0...0.05)
        check("slippage", slippage, 0...0.2)
        check("minimumOrder", minimumOrder, 0...Double.greatestFiniteMagnitude)
        return bad
    }
}
