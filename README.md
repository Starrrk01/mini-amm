# MiniAMM

A constant-product market maker for **one pair of ERC-20 tokens**, following the Uniswap V2 idea. The pool contract is also the LP token. Built with Solidity 0.8, OpenZeppelin 5 and Foundry.

## Quick start

```bash
git init
forge install foundry-rs/forge-std@v1.9.7 OpenZeppelin/openzeppelin-contracts@v5.1.0
forge test
```

## Interface

| Function | Purpose |
|---|---|
| `addLiquidity(aDesired, bDesired, minShares)` | deposit at the pool ratio, receive LP shares |
| `removeLiquidity(shares, minA, minB)` | burn shares, receive both tokens |
| `swap(tokenIn, amountIn, minAmountOut, to)` | exact-input swap, 0.3% fee |
| `quote`, `getAmountOut`, `getAmountIn` | pure price math |
| `sync()`, `skim(to)` | handle tokens sent directly to the pool |

## Differences from Uniswap V2

MiniAMM has a single pool: no factory, router or multi-hop routes. It has no flash swaps, no price oracle (TWAP), no protocol fee, no `permit` and no transaction deadline.

## Where `getAmountOut` comes from

Let `x`, `y` be the reserves, `dx` the input, `dy` the output. Only 99.7% of the input takes part in pricing:

```
(x + 0.997·dx) · (y − dy) = x · y
y − dy = x·y / (x + 0.997·dx)
dy     = y − x·y / (x + 0.997·dx)
dy     = 0.997·dx·y / (x + 0.997·dx)
dy     = 997·dx·y / (1000·x + 997·dx)      (integer form, rounded down)
```

The pool keeps the **whole** `dx`, so the product of the real reserves grows. That growth is the liquidity providers' fee.

## Price impact

Pool: 1,000,000 A and 4,000,000 B, spot price 4 B per A.

| Sell A | Receive B | Average price | Worse than spot |
|---:|---:|---:|---:|
| 1,000 | 3,984 | 3.984 | 0.40% |
| 10,000 | 39,486 | 3.949 | 1.29% |
| 50,000 | 189,931 | 3.799 | 5.03% |
| 100,000 | 362,644 | 3.626 | 9.34% |
| 250,000 | 798,078 | 3.192 | 20.19% |
| 500,000 | 1,330,663 | 2.661 | 33.47% |
| 1,000,000 | 1,996,995 | 1.997 | 50.08% |

```mermaid
xychart-beta
    title "Average price falls as the trade grows"
    x-axis "A sold (thousands)" [1, 10, 50, 100, 250, 500, 1000]
    y-axis "B received per A" 0 --> 4
    line [3.984, 3.949, 3.799, 3.626, 3.192, 2.661, 1.997]
```

## Security model

**Slippage.** The price can move while a transaction is pending. `minShares`, `minAmountA/B` and `minAmountOut` make the call revert if the result is worse than the caller accepts.

**Re-entrancy.** Tokens with callbacks (ERC-777 style) can call the pool in the middle of a transfer. Every state-changing pool function is `nonReentrant`, including `sync` and `skim`. Without that, `sync` during a deposit would count the incoming tokens twice. `swap` and `removeLiquidity` also update reserves before sending tokens out (checks, effects, interactions). Deposits pull tokens before updating reserves, so they rely on the guard.

**Share inflation.** The attacker makes one share very expensive so that a later depositor's shares round down to almost nothing. Three things work against it:

- reserves are internal, so a plain transfer does not change the share price;
- 1000 shares are locked at `DEAD`, so an attacker who donates and calls `sync()` gives most of the donation away to locked shares and other holders;
- `minShares` protects the depositor, and a deposit that would mint 0 shares reverts.

`sync()` is public, so donations *can* be counted on purpose. The attack then costs the attacker money, but it can still be used to grief. Depositors should set a real `minShares`.

**Rounding** always favours the pool, so reserves per share never decrease.

## Known limitations

- Fee-on-transfer tokens are not supported: the pool would record more than it received.
- Rebasing tokens are not supported: balances change behind the reserves' back.
- No protection against sandwich attacks beyond `minAmountOut`.
- No deadline: a transaction can execute much later if its limits still hold.
- The first depositor sets the price. A wrong ratio will be arbitraged at their expense.
- Extremely large amounts revert on `uint256` overflow.
- The contract has not been audited. It is a learning project.

## Tests

- unit tests with expected values calculated outside the contract;
- fuzz tests for `getAmountOut` and `getAmountIn`;
- invariants under random deposits, withdrawals and swaps: `k` never drops on a swap, reserves per share never drop, reserves match balances;
- re-entrancy attacks through a callback token.
