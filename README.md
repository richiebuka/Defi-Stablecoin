# DSCEngine: Decentralized Stablecoin Protocol

## Overview
DSCEngine is the core smart contract powering a decentralized stablecoin system. It implements an Exogenously Collateralized, Dollar-Pegged, Algorithmically Stable model similar to MakerDAO's DSS system but simplified to be more minimalistic. The protocol maintains a 1 DSC = $1 peg through collateral management and liquidation mechanisms.

## Key Features

- 🔒 **Overcollateralization**: Maintains 200% minimum collateralization ratio
- 🔄 **Multi-Collateral Support**: Accepts various crypto assets (e.g., WETH, WBTC)
- 🧾 **Oracle Integration**: Uses Chainlink price feeds for real-time valuations
- 🩺 **Health Factor**: Continuous monitoring with automated liquidations
- ✅ **Composability**: Supports deposit/mint and redeem/burn in single transactions

## Contract Architecture

### Collateral Management
- **Deposit Collateral**: Users lock accepted crypto assets as collateral
- **Mint DSC**: Generate stablecoins against deposited collateral
- **Redeem Collateral**: Burn DSC to retrieve collateral
- **Liquidations**: Incentivized liquidation of undercollateralized positions

### Economic Parameters
- **200% Minimum Collateralization** (LIQUIDATION_THRESHOLD)
- **10% Liquidation Bonus** to incentivize network stability
- **Chainlink Price Feeds** for real-time asset valuation

### Security Mechanisms
- **Reentrancy Protection**: Uses OpenZeppelin's ReentrancyGuard
- **Health Factor Checks**: Prevents actions that endanger protocol solvency
- **Transfer Safety**: Comprehensive error handling for token transfers

## Core Functions

### User Actions
1. `depositCollateralAndMintDsc()` - Single-transaction deposit and mint
2. `redeemCollateralForDsc()` - Single-transaction burn and redeem
3. `liquidate()` - Liquidate undercollateralized positions

### Protocol Management
- Chainlink Price Feed Integration
- CollateralRatio Monitoring
- Automated Liquidation Incentives

## Technical Implementation

### Key Components
- **DecentralizedStableCoin**: The ERC20 stablecoin contract
- **OracleLib**: Custom library for price feed interactions
- **ReentrancyGuard**: Protection against reentrancy attacks

### Data Structures
- `sPriceFeeds`: Mapping of collateral tokens to Chainlink price feeds
- `sCollateralDeposited`: Nested mapping tracking user collateral
- `sDscMinted`: User DSC borrowing records

### External Integrations
- **Chainlink**: Price data feeds for collateral valuation
- **OpenZeppelin**: Security contracts (IERC20, ReentrancyGuard)

## Auditing and Safety
- Comprehensive error handling (16 custom errors)
- Strict input validation
- Health factor monitoring at critical operations
- Reentrancy protection on all state-changing functions

## Usage Patterns

1. **Open Position**: Deposit collateral → Mint DSC
2. **Increase Leverage**: Add more collateral → Mint additional DSC
3. **Close Position**: Burn DSC → Withdraw collateral
4. **Liquidation**: Third parties liquidate risky positions for bonus

## Security Considerations

- All price data uses stale-checked oracle updates
- Minimum collateralization prevents insolvency
- Liquidation bonuses incentivize protocol stability maintenance
- Comprehensive error handling prevents invalid state transitions