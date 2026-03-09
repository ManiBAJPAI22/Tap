// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {IReceiptNFT} from "./interfaces/IReceiptNFT.sol";
import {MarketErrors} from "./libraries/MarketErrors.sol";

/// @title ReceiptNFT
/// @notice Per-market ERC-721 that serves as immutable proof of a settled claim.
/// @dev Deployed as an EIP-1167 minimal proxy clone. Only the parent Market can mint.
///      Uses _mint() instead of _safeMint() to prevent reentrancy via onERC721Received callback.
contract ReceiptNFT is ERC721, Initializable, IReceiptNFT {
    address private _marketAddr;
    string private _tokenName;
    string private _tokenSymbol;
    uint256 private _nextTokenId;

    mapping(uint256 => ClaimReceipt) private _receipts;

    constructor() ERC721("", "") {
        _disableInitializers();
    }

    function initialize(string memory name_, string memory symbol_, address market_) external initializer {
        _tokenName = name_;
        _tokenSymbol = symbol_;
        _marketAddr = market_;
        _nextTokenId = 1;
    }

    modifier onlyMarket() {
        if (msg.sender != _marketAddr) revert MarketErrors.OnlyMarket();
        _;
    }

    function mintReceipt(
        address to,
        address marketAddr,
        uint8 outcome,
        uint256 rotBurned,
        uint256 usdcPaid
    ) external onlyMarket returns (uint256 tokenId) {
        tokenId = _nextTokenId++;

        _receipts[tokenId] = ClaimReceipt({
            market: marketAddr,
            claimant: to,
            outcome: outcome,
            rotBurned: rotBurned,
            usdcPaid: usdcPaid,
            claimedAt: uint64(block.timestamp)
        });

        // Use _mint (not _safeMint) to prevent reentrancy via onERC721Received
        _mint(to, tokenId);
    }

    function getReceipt(uint256 tokenId) external view returns (ClaimReceipt memory) {
        _requireOwned(tokenId);
        return _receipts[tokenId];
    }

    function market() external view returns (address) {
        return _marketAddr;
    }

    function name() public view override(ERC721, IReceiptNFT) returns (string memory) {
        return _tokenName;
    }

    function symbol() public view override(ERC721, IReceiptNFT) returns (string memory) {
        return _tokenSymbol;
    }
}
