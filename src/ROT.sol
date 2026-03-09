// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {IROT} from "./interfaces/IROT.sol";
import {MarketErrors} from "./libraries/MarketErrors.sol";

/// @title ROT (Resolution Outcome Token)
/// @notice Per-market ERC-20 token. Minted 1:1 for winning shares at FINALIZED, burned on claim.
/// @dev Deployed as an EIP-1167 minimal proxy clone. Only the parent Market can mint/burn.
contract ROT is ERC20, Initializable, IROT {
    address private _market;
    string private _tokenName;
    string private _tokenSymbol;

    constructor() ERC20("", "") {
        _disableInitializers();
    }

    function initialize(string memory name_, string memory symbol_, address market_) external initializer {
        _tokenName = name_;
        _tokenSymbol = symbol_;
        _market = market_;
    }

    modifier onlyMarket() {
        if (msg.sender != _market) revert MarketErrors.OnlyMarket();
        _;
    }

    function mint(address to, uint256 amount) external onlyMarket {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyMarket {
        _burn(from, amount);
    }

    function market() external view returns (address) {
        return _market;
    }

    function name() public view override(ERC20, IROT) returns (string memory) {
        return _tokenName;
    }

    function symbol() public view override(ERC20, IROT) returns (string memory) {
        return _tokenSymbol;
    }

    function decimals() public pure override returns (uint8) {
        return 18;
    }
}
