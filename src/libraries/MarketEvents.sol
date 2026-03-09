// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title MarketEvents
/// @notice Events emitted by the DL-AMM system
library MarketEvents {
    event MarketCreated(
        address indexed market,
        address indexed admin,
        uint8 numOutcomes,
        uint64 openTimestamp,
        uint64 closeTimestamp
    );

    event MarketOpened(address indexed market, uint256 seedAmount);

    event MarketClosed(address indexed market, uint64 closedAt);

    event TradeExecuted(
        address indexed market,
        address indexed trader,
        uint8   indexed outcome,
        bool    isBuy,
        uint256 shareAmount,
        uint256 usdcCost,
        uint256 frictionFee,
        int256  newPrice
    );

    event MarketResolved(
        address indexed market,
        uint8   resolvedOutcome,
        bytes32 assertionId
    );

    event ResolutionDisputed(
        address indexed market,
        bytes32 assertionId
    );

    event MarketFinalized(
        address indexed market,
        uint8   resolvedOutcome,
        uint256 totalWinningShares,
        uint256 payoutPerShare
    );

    event ROTMinted(
        address indexed market,
        address indexed recipient,
        uint256 amount
    );

    event PayoutClaimed(
        address indexed market,
        address indexed claimant,
        uint256 rotBurned,
        uint256 usdcPaid,
        uint256 receiptTokenId
    );

    event EmergencyResolution(
        address indexed market,
        address indexed admin,
        string  reason
    );

    event MarketVoidedEvent(
        address indexed market,
        address indexed admin,
        string  reason
    );
}
