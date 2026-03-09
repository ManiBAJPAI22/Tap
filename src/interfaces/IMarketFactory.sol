// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {MarketParams} from "../types/MarketTypes.sol";

/// @notice Interface for the MarketFactory
interface IMarketFactory {
    function createMarket(MarketParams calldata params, uint256 seedAmount) external returns (address market);
    function marketImplementation() external view returns (address);
    function rotImplementation() external view returns (address);
    function receiptNFTImplementation() external view returns (address);
    function getMarket(uint256 index) external view returns (address);
    function marketCount() external view returns (uint256);
}
