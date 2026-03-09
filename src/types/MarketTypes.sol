// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Market lifecycle states
enum State {
    CREATED,         // 0 - Deployed, not yet open
    OPEN,            // 1 - Accepting trades
    CLOSED,          // 2 - Trading halted, awaiting resolution
    RESOLVED,        // 3 - Outcome asserted via UMA
    DISPUTE_WINDOW,  // 4 - UMA liveness period (unused in simplified flow)
    FINALIZED,       // 5 - Resolution confirmed, claims open
    VOIDED           // 6 - Emergency void, pro-rata refund
}

/// @notice Storage-packed market configuration (fits in 1 slot = 25 bytes)
struct MarketConfig {
    uint64 openTimestamp;     // 8 bytes  - when trading opens
    uint64 closeTimestamp;    // 8 bytes  - when trading closes
    uint32 positionCap;      // 4 bytes  - max shares per address per outcome (whole units)
    uint16 maxFrictionBps;   // 2 bytes  - exit fee at t=open, decays to 0
    uint8  numOutcomes;      // 1 byte   - 2-8 outcomes
    uint8  resolvedOutcome;  // 1 byte   - index of winning outcome
    State  state;            // 1 byte   - current lifecycle state
}

/// @notice Parameters for initializing a new market
struct MarketParams {
    address usdc;             // USDC token address
    address oov3;             // UMA OOV3 address
    address admin;            // Market admin (for emergency ops + resolution)
    address rot;              // ROT token address (set by factory)
    address receiptNFT;       // ReceiptNFT address (set by factory)
    uint64  openTimestamp;
    uint64  closeTimestamp;
    uint32  positionCap;      // Max shares per address per outcome (whole units)
    uint16  maxFrictionBps;   // Max exit friction in basis points
    uint8   numOutcomes;      // Number of outcomes (2-8)
    int256  bMax;             // SD59x18 max liquidity parameter
    int256  bMin;             // SD59x18 min liquidity parameter
    uint256 oov3Bond;         // UMA assertion bond in USDC (6 dec)
    uint64  oov3Liveness;     // UMA assertion liveness in seconds
    bytes32 oov3Identifier;   // UMA identifier
    string  questionText;     // Human-readable market question
}
