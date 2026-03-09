// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {SD59x18, sd, wrap, ZERO} from "@prb/math/sd59x18/ValueType.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";

import {LMSRMath} from "./libraries/LMSRMath.sol";
import {MarketErrors} from "./libraries/MarketErrors.sol";
import {MarketEvents} from "./libraries/MarketEvents.sol";
import {MarketConfig, MarketParams, State} from "./types/MarketTypes.sol";
import {IROT} from "./interfaces/IROT.sol";
import {IReceiptNFT} from "./interfaces/IReceiptNFT.sol";
import {
    IOptimisticOracleV3,
    OptimisticOracleV3CallbackRecipientInterface
} from "./interfaces/IOptimisticOracleV3.sol";

/// @title Market
/// @notice Core DL-AMM prediction market contract using LMSR pricing.
/// @dev Deployed as an EIP-1167 minimal proxy clone via MarketFactory.
contract Market is Initializable, ReentrancyGuard, OptimisticOracleV3CallbackRecipientInterface {
    using SafeERC20 for IERC20;

    // ══════════════════════════════════════════════════════════════════
    //                           STORAGE
    // ══════════════════════════════════════════════════════════════════

    /// @notice Packed market configuration (1 storage slot)
    MarketConfig public config;

    /// @notice USDC token
    IERC20 public usdc;

    /// @notice UMA Optimistic Oracle V3
    IOptimisticOracleV3 public oov3;

    /// @notice Market admin
    address public admin;

    /// @notice Resolution Outcome Token (per-market ERC-20)
    IROT public rot;

    /// @notice Receipt NFT (per-market ERC-721)
    IReceiptNFT public receiptNFT;

    /// @notice LMSR max liquidity parameter (at market open)
    SD59x18 public bMax;

    /// @notice LMSR min liquidity parameter (at market close)
    SD59x18 public bMin;

    /// @notice Share quantities per outcome (SD59x18-encoded)
    SD59x18[] public quantities;

    /// @notice Per-trader share positions: trader => outcome => shares (18 decimals)
    mapping(address => mapping(uint8 => uint256)) public positions;

    /// @notice Running total of shares per outcome (for computing totalWinningShares)
    mapping(uint8 => uint256) public totalSharesByOutcome;

    /// @notice Currently pending UMA assertion ID (bytes32(0) if none)
    bytes32 public activeAssertionId;

    /// @notice Pending resolution outcome (set during proposeResolution)
    uint8 public pendingOutcome;

    /// @notice UMA assertion bond in USDC (6 decimals)
    uint256 public oov3Bond;

    /// @notice UMA assertion liveness in seconds
    uint64 public oov3Liveness;

    /// @notice UMA identifier
    bytes32 public oov3Identifier;

    /// @notice Human-readable market question
    string public questionText;

    /// @notice USDC per 1e18 ROT shares (set at FINALIZED, 6-decimal precision)
    uint256 public payoutPerShare;

    /// @notice Total winning shares at finalization (18 decimals)
    uint256 public totalWinningShares;

    // ══════════════════════════════════════════════════════════════════
    //                           MODIFIERS
    // ══════════════════════════════════════════════════════════════════

    modifier onlyState(State required) {
        if (config.state != required) {
            revert MarketErrors.InvalidState(uint8(config.state), uint8(required));
        }
        _;
    }

    modifier onlyAdmin() {
        if (msg.sender != admin) revert MarketErrors.OnlyAdmin();
        _;
    }

    modifier onlyOOV3() {
        if (msg.sender != address(oov3)) revert MarketErrors.OnlyOOV3();
        _;
    }

    // ══════════════════════════════════════════════════════════════════
    //                       INITIALIZATION
    // ══════════════════════════════════════════════════════════════════

    constructor() {
        _disableInitializers();
    }

    /// @notice Initialize this market clone. Called once by MarketFactory.
    function initialize(MarketParams calldata params) external initializer {
        if (params.numOutcomes < 2 || params.numOutcomes > 8) {
            revert MarketErrors.InvalidNumOutcomes(params.numOutcomes);
        }
        if (params.openTimestamp >= params.closeTimestamp) {
            revert MarketErrors.InvalidTimestamps(params.openTimestamp, params.closeTimestamp);
        }
        if (params.bMax <= params.bMin || params.bMin <= int256(0)) {
            revert MarketErrors.InvalidLiquidityParams(params.bMax, params.bMin);
        }

        config = MarketConfig({
            openTimestamp: params.openTimestamp,
            closeTimestamp: params.closeTimestamp,
            positionCap: params.positionCap,
            maxFrictionBps: params.maxFrictionBps,
            numOutcomes: params.numOutcomes,
            resolvedOutcome: 0,
            state: State.CREATED
        });

        usdc = IERC20(params.usdc);
        oov3 = IOptimisticOracleV3(params.oov3);
        admin = params.admin;
        rot = IROT(params.rot);
        receiptNFT = IReceiptNFT(params.receiptNFT);

        bMax = wrap(params.bMax);
        bMin = wrap(params.bMin);

        // Initialize all quantities to zero
        for (uint8 i; i < params.numOutcomes; ++i) {
            quantities.push(ZERO);
        }

        oov3Bond = params.oov3Bond;
        oov3Liveness = params.oov3Liveness;
        oov3Identifier = params.oov3Identifier;
        questionText = params.questionText;
    }

    // ══════════════════════════════════════════════════════════════════
    //                         MARKET OPEN
    // ══════════════════════════════════════════════════════════════════

    /// @notice Seed and open the market for trading
    /// @param seedAmount USDC amount to seed (must cover b * ln(n))
    function open(uint256 seedAmount) external onlyState(State.CREATED) {
        SD59x18 currentB = _getCurrentB();
        SD59x18 requiredSeed = LMSRMath.maxLoss(currentB, config.numOutcomes);
        uint256 requiredUSDC = LMSRMath.toUSDCCeil(requiredSeed);

        if (seedAmount < requiredUSDC) {
            revert MarketErrors.InsufficientSeedDeposit(seedAmount, requiredUSDC);
        }

        usdc.safeTransferFrom(msg.sender, address(this), seedAmount);
        config.state = State.OPEN;

        emit MarketEvents.MarketOpened(address(this), seedAmount);
    }

    // ══════════════════════════════════════════════════════════════════
    //                           TRADING
    // ══════════════════════════════════════════════════════════════════

    /// @notice Buy shares for a given outcome
    /// @param outcome Outcome index (0-based)
    /// @param shareAmount Number of shares in 18-decimal fixed-point
    /// @return usdcCost USDC paid (6 decimals)
    function buy(uint8 outcome, uint256 shareAmount)
        external
        nonReentrant
        onlyState(State.OPEN)
        returns (uint256 usdcCost)
    {
        _requireTradingWindow();

        if (outcome >= config.numOutcomes) {
            revert MarketErrors.InvalidOutcome(outcome, config.numOutcomes);
        }
        if (shareAmount == 0) revert MarketErrors.ZeroAmount();

        // Position cap check
        uint256 currentPos = positions[msg.sender][outcome];
        uint256 newPos = currentPos + shareAmount;
        if (config.positionCap > 0) {
            uint256 capInShares = uint256(config.positionCap) * 1e18;
            if (newPos > capInShares) {
                revert MarketErrors.PositionCapExceeded(msg.sender, currentPos, capInShares);
            }
        }

        // Compute LMSR cost delta
        SD59x18 currentB = _getCurrentB();
        SD59x18 costDelta = LMSRMath.tradeCost(
            _getQuantities(), currentB, outcome, wrap(int256(shareAmount))
        );

        // Convert to USDC (ceiling — user pays more)
        usdcCost = LMSRMath.toUSDCCeil(costDelta);

        // Effects
        quantities[outcome] = quantities[outcome] + wrap(int256(shareAmount));
        positions[msg.sender][outcome] = newPos;
        totalSharesByOutcome[outcome] += shareAmount;

        // Interactions
        usdc.safeTransferFrom(msg.sender, address(this), usdcCost);

        // Event
        SD59x18 newPrice = LMSRMath.price(_getQuantities(), currentB, outcome);
        emit MarketEvents.TradeExecuted(
            address(this), msg.sender, outcome, true,
            shareAmount, usdcCost, 0, newPrice.unwrap()
        );
    }

    /// @notice Sell shares for a given outcome
    /// @param outcome Outcome index (0-based)
    /// @param shareAmount Number of shares in 18-decimal fixed-point
    /// @return usdcReceived USDC received after friction (6 decimals)
    function sell(uint8 outcome, uint256 shareAmount)
        external
        nonReentrant
        onlyState(State.OPEN)
        returns (uint256 usdcReceived)
    {
        _requireTradingWindow();

        if (outcome >= config.numOutcomes) {
            revert MarketErrors.InvalidOutcome(outcome, config.numOutcomes);
        }
        if (shareAmount == 0) revert MarketErrors.ZeroAmount();

        // Long-only: can't sell more than held
        uint256 currentPos = positions[msg.sender][outcome];
        if (shareAmount > currentPos) {
            revert MarketErrors.InsufficientShares(msg.sender, outcome, shareAmount, currentPos);
        }

        // Compute LMSR cost delta (negative for sells)
        SD59x18 currentB = _getCurrentB();
        SD59x18 costDelta = LMSRMath.tradeCost(
            _getQuantities(), currentB, outcome, wrap(-int256(shareAmount))
        );

        // costDelta is negative for sells — negate to get gross payout
        uint256 grossUSDC = LMSRMath.toUSDC(wrap(-costDelta.unwrap()));

        // Apply exit friction
        uint16 currentFriction = LMSRMath.frictionBps(
            config.maxFrictionBps,
            config.openTimestamp,
            config.closeTimestamp,
            uint64(block.timestamp)
        );
        uint256 fee = (grossUSDC * uint256(currentFriction)) / 10_000;
        usdcReceived = grossUSDC - fee;

        // Effects
        quantities[outcome] = quantities[outcome] - wrap(int256(shareAmount));
        positions[msg.sender][outcome] = currentPos - shareAmount;
        totalSharesByOutcome[outcome] -= shareAmount;

        // Interactions
        usdc.safeTransfer(msg.sender, usdcReceived);

        // Event
        SD59x18 newPrice = LMSRMath.price(_getQuantities(), currentB, outcome);
        emit MarketEvents.TradeExecuted(
            address(this), msg.sender, outcome, false,
            shareAmount, usdcReceived, fee, newPrice.unwrap()
        );
    }

    // ══════════════════════════════════════════════════════════════════
    //                         RESOLUTION
    // ══════════════════════════════════════════════════════════════════

    /// @notice Close the market for trading (can be called by anyone after close time)
    function closeMarket() external onlyState(State.OPEN) {
        if (block.timestamp < config.closeTimestamp) revert MarketErrors.MarketNotClosed();
        config.state = State.CLOSED;
        emit MarketEvents.MarketClosed(address(this), uint64(block.timestamp));
    }

    /// @notice Propose a resolution outcome via UMA OOV3
    /// @param outcome The proposed winning outcome index
    /// @return assertionId The UMA assertion ID
    function proposeResolution(uint8 outcome)
        external
        onlyAdmin
        returns (bytes32 assertionId)
    {
        // Allow calling from OPEN (auto-close) or CLOSED
        if (config.state == State.OPEN) {
            if (block.timestamp < config.closeTimestamp) revert MarketErrors.MarketNotClosed();
            config.state = State.CLOSED;
            emit MarketEvents.MarketClosed(address(this), uint64(block.timestamp));
        }
        if (config.state != State.CLOSED) {
            revert MarketErrors.InvalidState(uint8(config.state), uint8(State.CLOSED));
        }

        if (outcome >= config.numOutcomes) {
            revert MarketErrors.InvalidOutcome(outcome, config.numOutcomes);
        }
        if (activeAssertionId != bytes32(0)) {
            revert MarketErrors.AssertionAlreadyActive();
        }

        // Build claim
        bytes memory claim = abi.encodePacked(
            "Market resolution: outcome ",
            _uint8ToString(outcome),
            " for: ",
            questionText
        );

        // Transfer bond from admin and approve to OOV3
        usdc.safeTransferFrom(msg.sender, address(this), oov3Bond);
        usdc.forceApprove(address(oov3), oov3Bond);

        // Submit assertion
        assertionId = oov3.assertTruth(
            claim,
            msg.sender,          // asserter
            address(this),       // callbackRecipient
            address(0),          // no escalation manager
            oov3Liveness,
            IERC20(address(usdc)),
            oov3Bond,
            oov3Identifier,
            bytes32(0)           // domainId
        );

        activeAssertionId = assertionId;
        pendingOutcome = outcome;
        config.state = State.RESOLVED;

        emit MarketEvents.MarketResolved(address(this), outcome, assertionId);
    }

    /// @notice UMA OOV3 callback when assertion is resolved
    function assertionResolvedCallback(
        bytes32 assertionId,
        bool assertedTruthfully
    ) external override onlyOOV3 {
        if (assertionId != activeAssertionId) {
            revert MarketErrors.InvalidAssertionId(assertionId, activeAssertionId);
        }

        // Idempotency guard
        if (config.state == State.FINALIZED) return;

        if (assertedTruthfully) {
            config.resolvedOutcome = pendingOutcome;
            config.state = State.FINALIZED;

            // Compute payout per share
            totalWinningShares = totalSharesByOutcome[pendingOutcome];
            if (totalWinningShares > 0) {
                uint256 usdcBalance = usdc.balanceOf(address(this));
                // payoutPerShare = (usdcBalance * 1e18) / totalWinningShares
                // This gives USDC (6 dec) per 1e18 shares
                payoutPerShare = (usdcBalance * 1e18) / totalWinningShares;
            }

            emit MarketEvents.MarketFinalized(
                address(this),
                pendingOutcome,
                totalWinningShares,
                payoutPerShare
            );
        } else {
            // Disputed and resolved as false — reset to CLOSED for re-proposal
            config.state = State.CLOSED;
            activeAssertionId = bytes32(0);

            emit MarketEvents.ResolutionDisputed(address(this), assertionId);
        }
    }

    /// @notice UMA OOV3 callback when assertion is disputed
    function assertionDisputedCallback(bytes32 assertionId) external override onlyOOV3 {
        emit MarketEvents.ResolutionDisputed(address(this), assertionId);
    }

    // ══════════════════════════════════════════════════════════════════
    //                        ROT + CLAIMS
    // ══════════════════════════════════════════════════════════════════

    /// @notice Mint ROT for winning positions. Call after market is FINALIZED.
    function mintROT() external onlyState(State.FINALIZED) {
        uint8 winOutcome = config.resolvedOutcome;
        uint256 winShares = positions[msg.sender][winOutcome];
        if (winShares == 0) revert MarketErrors.NothingToClaim();

        // Zero out position to prevent double-mint
        positions[msg.sender][winOutcome] = 0;

        // Mint ROT 1:1
        rot.mint(msg.sender, winShares);

        emit MarketEvents.ROTMinted(address(this), msg.sender, winShares);
    }

    /// @notice Claim USDC payout by burning ROT
    /// @param amount ROT amount to burn (18 decimals)
    /// @return usdcPaid USDC transferred (6 decimals)
    /// @return receiptId Minted receipt NFT token ID
    function claim(uint256 amount)
        external
        nonReentrant
        onlyState(State.FINALIZED)
        returns (uint256 usdcPaid, uint256 receiptId)
    {
        if (amount == 0) revert MarketErrors.ZeroAmount();

        uint256 rotBalance = rot.balanceOf(msg.sender);
        if (rotBalance == 0) revert MarketErrors.NothingToClaim();
        if (amount > rotBalance) {
            revert MarketErrors.ClaimAmountExceedsBalance(amount, rotBalance);
        }

        // Calculate USDC payout
        usdcPaid = (amount * payoutPerShare) / 1e18;

        // CEI: Effects first
        rot.burn(msg.sender, amount);

        // Interactions: transfer USDC, mint receipt
        usdc.safeTransfer(msg.sender, usdcPaid);

        receiptId = receiptNFT.mintReceipt(
            msg.sender,
            address(this),
            config.resolvedOutcome,
            amount,
            usdcPaid
        );

        emit MarketEvents.PayoutClaimed(address(this), msg.sender, amount, usdcPaid, receiptId);
    }

    // ══════════════════════════════════════════════════════════════════
    //                           ADMIN
    // ══════════════════════════════════════════════════════════════════

    /// @notice Emergency void — cancels the market from any non-FINALIZED state
    function voidMarket(string calldata reason) external onlyAdmin {
        if (config.state == State.FINALIZED) {
            revert MarketErrors.InvalidState(uint8(config.state), uint8(State.OPEN));
        }
        if (config.state == State.VOIDED) revert MarketErrors.MarketVoided();

        config.state = State.VOIDED;
        emit MarketEvents.MarketVoidedEvent(address(this), msg.sender, reason);
    }

    // ══════════════════════════════════════════════════════════════════
    //                          VIEW FUNCTIONS
    // ══════════════════════════════════════════════════════════════════

    /// @notice Get the current price of a single outcome
    function getPrice(uint8 outcome) external view returns (int256) {
        return LMSRMath.price(_getQuantities(), _getCurrentB(), outcome).unwrap();
    }

    /// @notice Get all outcome prices
    function getAllPrices() external view returns (int256[] memory) {
        SD59x18[] memory prices = LMSRMath.allPrices(_getQuantities(), _getCurrentB());
        int256[] memory result = new int256[](prices.length);
        for (uint256 i; i < prices.length; ++i) {
            result[i] = prices[i].unwrap();
        }
        return result;
    }

    /// @notice Preview the USDC cost of a trade
    function getCost(uint8 outcome, uint256 shareAmount, bool isBuy) external view returns (uint256) {
        SD59x18 amount = isBuy ? wrap(int256(shareAmount)) : wrap(-int256(shareAmount));
        SD59x18 costDelta = LMSRMath.tradeCost(_getQuantities(), _getCurrentB(), outcome, amount);

        if (isBuy) {
            return LMSRMath.toUSDCCeil(costDelta);
        } else {
            uint256 grossUSDC = LMSRMath.toUSDC(wrap(-costDelta.unwrap()));
            uint16 friction = LMSRMath.frictionBps(
                config.maxFrictionBps,
                config.openTimestamp,
                config.closeTimestamp,
                uint64(block.timestamp)
            );
            uint256 fee = (grossUSDC * uint256(friction)) / 10_000;
            return grossUSDC - fee;
        }
    }

    /// @notice Get the packed market config
    function getConfig() external view returns (MarketConfig memory) {
        return config;
    }

    /// @notice Get all quantity values as int256 array
    function getQuantities() external view returns (int256[] memory) {
        int256[] memory result = new int256[](quantities.length);
        for (uint256 i; i < quantities.length; ++i) {
            result[i] = quantities[i].unwrap();
        }
        return result;
    }

    /// @notice Get a trader's position for a given outcome
    function getPosition(address trader, uint8 outcome) external view returns (uint256) {
        return positions[trader][outcome];
    }

    /// @notice Get the current dynamic liquidity parameter b
    function getCurrentB() external view returns (int256) {
        return _getCurrentB().unwrap();
    }

    // ══════════════════════════════════════════════════════════════════
    //                       INTERNAL HELPERS
    // ══════════════════════════════════════════════════════════════════

    function _getCurrentB() internal view returns (SD59x18) {
        return LMSRMath.dynamicB(
            bMax, bMin,
            config.openTimestamp, config.closeTimestamp,
            uint64(block.timestamp)
        );
    }

    function _getQuantities() internal view returns (SD59x18[] memory q) {
        uint256 n = quantities.length;
        q = new SD59x18[](n);
        for (uint256 i; i < n; ++i) {
            q[i] = quantities[i];
        }
    }

    function _requireTradingWindow() internal view {
        if (block.timestamp < config.openTimestamp) revert MarketErrors.MarketNotOpen();
        if (block.timestamp >= config.closeTimestamp) revert MarketErrors.MarketNotOpen();
    }

    function _uint8ToString(uint8 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        uint8 temp = value;
        uint8 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + uint8(value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}
