# TradeScore

A trading behavior reputation smart contract built on the Stacks blockchain using Clarity. TradeScore tracks transaction volume, win rates, and slippage patterns to calculate time-decay adjusted reputation scores for active traders.

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Technical Specifications](#technical-specifications)
- [Installation](#installation)
- [Usage](#usage)
- [Contract Functions](#contract-functions)
- [Scoring System](#scoring-system)
- [Deployment](#deployment)
- [Security Notes](#security-notes)

## Overview

TradeScore provides an on-chain reputation system for traders, enabling protocols, DAOs, and users to assess trading performance based on objective metrics. The contract maintains historical trade data and calculates composite scores that decay over time, incentivizing consistent trading activity.

## Features

- **Comprehensive Trade Tracking**: Records volume, win/loss outcomes, slippage, and trade type for each transaction
- **Time-Decay Scoring**: Scores naturally decay over time (5% per period) to prioritize recent activity
- **Multi-Factor Reputation**: Composite score based on volume (30%), win rate (40%), and slippage performance (30%)
- **Tiered Classification**: Automatic tier assignment based on cumulative trading volume
- **Rolling Trade History**: Stores the last 100 trades per trader for historical analysis
- **Batch Operations**: Record up to 10 trades in a single transaction
- **Authorized Reporters**: Delegated reporting system for protocol integrations
- **Transparent Scoring**: On-chain accessible score breakdowns and weight configurations
- **Trader Comparison**: Built-in function to compare two traders' reputation scores

## Technical Specifications

| Parameter | Value |
|-----------|-------|
| Blockchain | Stacks |
| Language | Clarity |
| Score Precision | 6 decimal places (1,000,000 units = 1.0) |
| Maximum Score | 100.0 |
| Base Score | 50.0 |
| Decay Factor | 5% per period |
| Decay Period | 144 blocks (~1 day) |
| Max Rolling Trades | 100 per trader |
| Batch Size Limit | 10 trades |

### Volume Tiers

| Tier | Volume Threshold |
|------|------------------|
| 0 | < 1,000 STX |
| 1 | >= 1,000 STX |
| 2 | >= 10,000 STX |
| 3 | >= 100,000 STX |

### Slippage Thresholds

| Rating | Slippage (basis points) |
|--------|------------------------|
| Excellent | < 50 (0.5%) |
| Good | < 100 (1%) |
| Acceptable | < 200 (2%) |

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v1.0.0 or higher
- Node.js v16 or higher (for testing)

### Setup

1. Clone the repository:
```bash
git clone https://github.com/your-org/TradeScore.git
cd TradeScore
```

2. Install dependencies:
```bash
cd TradeScore_contract
npm install
```

3. Verify the installation:
```bash
clarinet check
```

## Usage

### Register as a Trader

Before recording trades, a trader must register:

```clarity
(contract-call? .TradeScore register-trader)
```

### Record a Trade

Record a single trade with volume, outcome, slippage, and type:

```clarity
(contract-call? .TradeScore record-trade
    'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7  ;; trader principal
    u1000000000                                   ;; volume (1000 STX in micro-units)
    true                                          ;; is-win
    u75                                           ;; slippage in basis points (0.75%)
    "buy")                                        ;; trade type
```

### Record Multiple Trades (Batch)

Record up to 10 trades in a single transaction:

```clarity
(contract-call? .TradeScore record-trades-batch
    'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7
    (list
        { volume: u500000000, is-win: true, slippage-bps: u50, trade-type: "buy" }
        { volume: u750000000, is-win: false, slippage-bps: u120, trade-type: "sell" }
    ))
```

### Query Trader Score

Get the current decay-adjusted score:

```clarity
(contract-call? .TradeScore get-current-score 'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7)
```

Response:
```clarity
(some { raw-score: u65000000, decayed-score: u61750000, tier: u1 })
```

### Get Score Breakdown

View the individual components of a trader's score:

```clarity
(contract-call? .TradeScore get-score-breakdown 'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7)
```

## Contract Functions

### Administrative Functions

| Function | Description | Access |
|----------|-------------|--------|
| `add-reporter` | Add an authorized trade reporter | Owner only |
| `remove-reporter` | Remove an authorized reporter | Owner only |
| `set-oracle` | Set the oracle address for price feeds | Owner only |

### Core Functions

| Function | Description | Access |
|----------|-------------|--------|
| `register-trader` | Register calling address as a trader | Public |
| `record-trade` | Record a single trade for a trader | Reporter or Self |
| `record-trades-batch` | Record up to 10 trades at once | Reporter or Self |
| `refresh-decay` | Manually refresh decay calculation | Public |

### Read-Only Functions

| Function | Description | Returns |
|----------|-------------|---------|
| `get-trader-profile` | Complete trader profile data | Trader map entry |
| `get-current-score` | Raw and decay-adjusted scores | Score tuple |
| `get-trader-stats` | Aggregated trader statistics | Stats tuple |
| `get-trade-record` | Specific trade by index | Trade record |
| `get-latest-trade-index` | Current rolling index | uint |
| `get-global-stats` | Platform-wide statistics | Stats tuple |
| `is-registered` | Check if trader is registered | bool |
| `is-reporter` | Check if address is authorized | bool |
| `get-score-breakdown` | Individual score components | Breakdown tuple |
| `compare-traders` | Compare two traders' scores | Comparison tuple |
| `get-tier-thresholds` | Volume tier boundaries | Thresholds tuple |
| `get-scoring-weights` | Weight configuration | Weights tuple |

## Scoring System

### Composite Score Calculation

The TradeScore composite score is calculated using three weighted components:

```
Composite Score = (Volume Score * 0.30) + (Win Rate Score * 0.40) + (Slippage Score * 0.30)
```

### Volume Score

Calculated based on cumulative trading volume with tier-based interpolation:
- Tier 0 (< 1,000 STX): Linear scaling from 0 to 50
- Tier 1 (1,000 - 10,000 STX): Linear scaling from 50 to 75
- Tier 2 (10,000 - 100,000 STX): Linear scaling from 75 to 100
- Tier 3 (>= 100,000 STX): Maximum score of 100

### Win Rate Score

Directly proportional to the win rate:
```
Win Rate Score = (Winning Trades / Total Trades) * 100
```

### Slippage Score

Inversely proportional to average slippage:
- Excellent (< 0.5%): 100 points
- Good (< 1%): 85 points
- Acceptable (< 2%): 70 points
- Poor (>= 10%): 20 points
- Between thresholds: Linear interpolation

### Time Decay

Scores decay by 5% per period (144 blocks, approximately 1 day) to reward consistent activity:
```
Decayed Score = Raw Score * (0.95 ^ periods_elapsed)
```

Maximum decay application: 10 periods (approximately 10 days of inactivity).

## Deployment

### Local Development (Devnet)

1. Start the Clarinet console:
```bash
clarinet console
```

2. Deploy and interact with the contract in the REPL.

### Testnet Deployment

1. Configure your testnet settings in `settings/Testnet.toml`

2. Deploy using Clarinet:
```bash
clarinet deploy --testnet
```

### Mainnet Deployment

1. Ensure thorough testing on testnet

2. Configure mainnet settings in `settings/Mainnet.toml`

3. Deploy using Clarinet:
```bash
clarinet deploy --mainnet
```

### Post-Deployment Setup

After deployment, the contract owner should:

1. Add authorized reporters for integrated protocols:
```clarity
(contract-call? .TradeScore add-reporter 'SP_REPORTER_PRINCIPAL)
```

2. (Optional) Set oracle address for price feed integration:
```clarity
(contract-call? .TradeScore set-oracle 'SP_ORACLE_PRINCIPAL)
```

## Security Notes

### Access Control

- **Contract Owner**: The deploying address has exclusive access to administrative functions including adding/removing reporters and setting the oracle address.
- **Authorized Reporters**: Can record trades on behalf of any registered trader, designed for protocol integrations.
- **Self-Reporting**: Traders can record their own trades without authorization.

### Input Validation

- Volume must be greater than zero
- Slippage is capped at 10,000 basis points (100%)
- Traders cannot register twice

### Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | ERR_UNAUTHORIZED | Caller lacks required permissions |
| u101 | ERR_TRADER_NOT_FOUND | Trader not registered |
| u102 | ERR_INVALID_AMOUNT | Volume is zero or invalid |
| u103 | ERR_ALREADY_REGISTERED | Trader already registered |
| u104 | ERR_INVALID_SLIPPAGE | Slippage exceeds maximum |
| u105 | ERR_ORACLE_NOT_SET | Oracle not configured |
| u106 | ERR_INVALID_SCORE | Score calculation error |

### Best Practices

1. **Reporter Trust**: Only authorize trusted protocols as reporters to prevent score manipulation.
2. **Regular Decay Refresh**: For accurate scores, call `refresh-decay` before critical decisions if a trader has been inactive.
3. **Score Interpretation**: Always use `get-current-score` rather than stored values to account for time decay.
4. **Batch Limits**: The batch function limits to 10 trades to prevent transaction size issues.

### Limitations

- Rolling trade history stores only the last 100 trades per trader
- Time decay is calculated for a maximum of 10 periods; extended inactivity beyond this caps the decay
- No mechanism to unregister traders or delete trade records (immutable history)

## License

MIT License

## Contributing

Contributions are welcome. Please submit issues and pull requests to the repository.
