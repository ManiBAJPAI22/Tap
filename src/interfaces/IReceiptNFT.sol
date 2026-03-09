// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Interface for the Receipt NFT (shared ERC-721 for claim proofs)
interface IReceiptNFT {
    struct ClaimReceipt {
        address market;
        address claimant;
        uint8   outcome;
        uint256 rotBurned;
        uint256 usdcPaid;
        uint64  claimedAt;
    }

    function initialize(string memory name_, string memory symbol_, address market_) external;

    function mintReceipt(
        address to,
        address market,
        uint8   outcome,
        uint256 rotBurned,
        uint256 usdcPaid
    ) external returns (uint256 tokenId);

    function getReceipt(uint256 tokenId) external view returns (ClaimReceipt memory);
    function market() external view returns (address);
}
