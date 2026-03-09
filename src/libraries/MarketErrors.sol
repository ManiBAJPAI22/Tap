// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title MarketErrors
/// @notice Custom errors for the DL-AMM system
library MarketErrors {
    // --- State machine ---
    error InvalidState(uint8 current, uint8 required);
    error MarketNotOpen();
    error MarketNotFinalized();
    error MarketNotClosed();
    error MarketAlreadyResolved();
    error MarketVoided();

    // --- Trading ---
    error ZeroAmount();
    error InvalidOutcome(uint8 outcome, uint8 numOutcomes);
    error PositionCapExceeded(address trader, uint256 current, uint256 cap);
    error InsufficientShares(address trader, uint8 outcome, uint256 requested, uint256 held);

    // --- Financial ---
    error InsufficientSeedDeposit(uint256 provided, uint256 required);
    error TransferFailed();

    // --- Access ---
    error OnlyFactory();
    error OnlyAdmin();
    error OnlyOOV3();
    error Unauthorized();
    error OnlyMarket();

    // --- Oracle ---
    error AssertionAlreadyActive();
    error InvalidAssertionId(bytes32 provided, bytes32 expected);

    // --- Claims ---
    error NothingToClaim();
    error ClaimAmountExceedsBalance(uint256 requested, uint256 balance);

    // --- Initialization ---
    error AlreadyInitialized();
    error InvalidTimestamps(uint64 open, uint64 close);
    error InvalidNumOutcomes(uint8 numOutcomes);
    error InvalidLiquidityParams(int256 bMax, int256 bMin);
}
