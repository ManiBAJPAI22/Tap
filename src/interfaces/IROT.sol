// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Interface for the Resolution Outcome Token (per-market ERC-20)
interface IROT is IERC20 {
    function initialize(string memory name_, string memory symbol_, address market_) external;
    function mint(address to, uint256 amount) external;
    function burn(address from, uint256 amount) external;
    function market() external view returns (address);
}
