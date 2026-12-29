# Stable Coin – Solidity Assignment

**Technologies Used:** Solidity, Foundry (Forge), forge-std

## Project Description

This assignment implements a **collateral-backed stablecoin** in Solidity.
Users deposit ETH as collateral into the `StableCoinEngine` vault and mint
**sUSD** (Stable USD), an ERC20 token intended to track $1, against it. The
ETH price comes from a `MockPriceFeed` (a stand-in for a Chainlink ETH/USD
feed, starting at $2,000/ETH) whose price can be changed to simulate market
moves.

Every position must stay at least **150% collateralized** — $150 of ETH for
every $100 of sUSD debt. This is enforced through a **health factor**:

```
healthFactor = (collateralValueUsd * 100 / 150) / debt      (scaled by 1e18)
```

A health factor of 1e18 or above is safe; minting or withdrawing collateral
reverts if it would push the health factor below 1. If the ETH price drops
and a position falls below 150%, anyone can **liquidate** it: the liquidator
burns sUSD to repay the debt and receives the equivalent ETH plus a **10%
liquidation bonus**, which keeps the system solvent and incentivizes
liquidators. All amounts (ETH, USD values, sUSD debt, price) use 1e18
fixed-point scaling.

## Key Features

- `StableCoin.sol` – minimal hand-written ERC20 (sUSD, 18 decimals) with
  `transfer`, `approve`, `transferFrom`; only the engine can `mint`/`burn`
- `StableCoinEngine.sol` – the vault: collateral accounting, debt tracking,
  health-factor checks and liquidations, with a reentrancy guard
- `MockPriceFeed.sol` – settable ETH/USD price (1e18 scaled) with a
  Chainlink-style `latestRoundData()`
- `depositCollateral()` – deposit ETH collateral
- `mintStableCoin(amount)` – mint sUSD, reverts below a 150% ratio
- `depositCollateralAndMint(amount)` – deposit and mint in one transaction
- `burnStableCoin(amount)` – repay debt by burning sUSD (approve first)
- `withdrawCollateral(amount)` – withdraw ETH if the health factor stays ≥ 1
- `burnAndWithdrawCollateral(burn, collateral)` – repay and withdraw together
- `liquidate(user, debtToCover)` – repay an undercollateralized user's debt
  and seize collateral + 10% bonus
- Views: `getHealthFactor`, `getAccountInformation`, `getMaxMintable`,
  `getCollateralValue`, `getUsdValue`, `getEthAmountFromUsd`
- Custom errors (`HealthFactorTooLow`, `HealthFactorOk`,
  `InsufficientCollateral`, `InsufficientDebt`, …) and events for deposits,
  mints, burns, withdrawals and liquidations

## Project Structure

```
src/
  StableCoin.sol        sUSD ERC20 token (engine-only mint/burn)
  StableCoinEngine.sol  Collateral vault, health factor, liquidation
  MockPriceFeed.sol     Settable ETH/USD price feed
test/
  StableCoin.t.sol      Foundry tests
script/
  Deploy.s.sol          Deployment script
```

## Testing

Tested with Foundry. **All 16 tests passed**, covering collateral deposits,
minting within and beyond the 150% limit, the max-mintable calculation,
burning to repay debt, collateral withdrawals that keep or break the health
factor, price-feed conversions, a price crash from $2,000 to $1,200 leading
to full and partial liquidation with the 10% bonus, liquidation of a healthy
position reverting, engine-only mint/burn access control, and standard
ERC20 transfer/allowance behaviour.

## How to Run

```bash
forge install foundry-rs/forge-std
forge test -vv
```

Deploy locally with Anvil:

```bash
anvil
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```
