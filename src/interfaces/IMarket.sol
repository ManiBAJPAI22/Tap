// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {MarketConfig, MarketParams, State} from "../types/MarketTypes.sol";

/// @notice Interface for the DL-AMM Market contract
interface IMarket {
    // --- Initialization ---
    function initialize(MarketParams calldata params) external;
    function open(uint256 seedAmount) external;

    // --- Trading ---
    function buy(uint8 outcome, uint256 shareAmount) external returns (uint256 usdcCost);
    function sell(uint8 outcome, uint256 shareAmount) external returns (uint256 usdcReceived);

    // --- Resolution ---
    function proposeResolution(uint8 outcome) external returns (bytes32 assertionId);

    // --- ROT + Claims ---
    function mintROT() external;
    function claim(uint256 amount) external returns (uint256 usdcPaid, uint256 receiptId);

    // --- Views ---
    function getPrice(uint8 outcome) external view returns (int256);
    function getAllPrices() external view returns (int256[] memory);
    function getCost(uint8 outcome, uint256 shareAmount, bool isBuy) external view returns (uint256);
    function getConfig() external view returns (MarketConfig memory);
    function getQuantities() external view returns (int256[] memory);
    function getPosition(address trader, uint8 outcome) external view returns (uint256);
    function getCurrentB() external view returns (int256);

    // --- Admin ---
    function voidMarket(string calldata reason) external;
}
