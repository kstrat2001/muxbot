# DeskEngine

The trading desk's own simulated trading: prices in, simulated trades and an account out. There is no network, clock, key or order code here, and no model. The same prices and settings always give the same result, so testing on past prices and running forward use the same code.

It is for research only: simulated, not financial advice, and used at your own risk. See the [disclaimer](../DISCLAIMER.md).

It was written from the description below, not from another project's code.

## The idea

Coin prices often overshoot and bounce back. The engine buys a little when a coin is below its recent average, buys more if it keeps falling, and sells once it rebounds above the average price paid. It takes many small gains and carries the risk of a long fall. Nothing here shows that it works: that's what testing is for.

## The rules

1. **Look.** At each bar's close, update each coin's moving average and its recent daily range (`CoinTrack`).
2. **Choose coins.** Of the coins that trade enough, prefer the ones that move most, up to a set number at once.
3. **First buy.** A small resting order a set distance below the average.
4. **Later buys.** Once the price is a set step below the average paid, wait for a small turn upward, then buy. The step is wider when the coin moves more and when more is held.
5. **Sell** at a set gain above the average paid, after fees and funding. Optionally let it run and sell on a small turn downward.
6. **Caps** per coin and for the account, checked again when an order fills.
7. **Stuck positions.** Near its cap and still falling, a small part is sold at a loss, within a daily allowance.
8. **Account loss limit.** At a set fall from its highest value the desk stops buying, then holds or closes everything, as chosen at the start.
9. **Pause.** No new buys; rules 5, 7 and 8 go on.

## How a bar is simulated

- An order is decided at one bar's close and can fill only on a later bar.
- A resting order fills only when the price passes through it, not when it touches it.
- When a bar could have hit both the loss limit and a gain, the loss counts and the gain doesn't.
- Fees apply both ways, slippage to every order that takes the market price, and funding to what's held.
- An account worth nothing or less is wiped out and stays at zero.

## Testing on past prices

`desk-replay` runs the rules over price files and compares them with holding Bitcoin, holding every coin equally, and buying at random as often under the same caps:

```bash
swift run -c release --package-path DeskEngine desk-replay <prices folder> <settings.json> <from> <to> <output folder> [balance] [random runs]
```

Dates are `YYYY-MM-DD` in UTC, and `<to>` isn't included. Each coin has `BTC.csv` (`time,open,high,low,close,volume`, time in milliseconds when the bar opens, volume in dollars) and `BTC.funding.csv` (`time,rate`). A coin may start late or end early: one that ends is sold at its last price. A gap, a price that can't be real or a missing funding file stops the run. It writes `report.json` (shares, not percents; times in seconds) and `equity.csv`.

`swift test --package-path DeskEngine` runs the tests on a Mac or Linux.
