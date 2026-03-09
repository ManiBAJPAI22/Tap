// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title TapContract
/// @notice Stub registry mapping event IDs to Market addresses.
/// @dev Placeholder for the existing TAP event creation system. Will be replaced
///      with the actual TapContract in production.
contract TapContract is Ownable {
    mapping(bytes32 => address) public eventMarkets;

    event MarketRegistered(bytes32 indexed eventId, address indexed market);

    constructor() Ownable(msg.sender) {}

    function registerMarket(bytes32 eventId, address market) external onlyOwner {
        require(eventMarkets[eventId] == address(0), "TapContract: already registered");
        eventMarkets[eventId] = market;
        emit MarketRegistered(eventId, market);
    }

    function getMarket(bytes32 eventId) external view returns (address) {
        return eventMarkets[eventId];
    }
}
