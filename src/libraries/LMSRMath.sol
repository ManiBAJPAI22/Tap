// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {SD59x18, sd, wrap, ZERO} from "@prb/math/sd59x18/ValueType.sol";
import {convert} from "@prb/math/sd59x18/Conversions.sol";

/// @title LMSRMath
/// @notice Pure math library for LMSR cost function, pricing, friction, and USDC conversion.
/// @dev All quantities use SD59x18 (18-decimal signed fixed-point). USDC uses 6 decimals.
///      The log-sum-exp trick is used throughout to prevent exp() overflow.
library LMSRMath {
    /// @notice Compute LMSR cost function: C(q) = b * (m + ln(sum(exp(q_i/b - m))))
    /// @dev Uses log-sum-exp trick where m = max(q_i / b) to keep all exp() args <= 0.
    /// @param quantities Share quantities per outcome, SD59x18-encoded
    /// @param b Liquidity parameter, must be > 0
    /// @return c The cost function value
    function cost(SD59x18[] memory quantities, SD59x18 b) internal pure returns (SD59x18 c) {
        uint256 n = quantities.length;

        // Compute scaled values: scaled_i = q_i / b
        SD59x18[] memory scaled = new SD59x18[](n);
        SD59x18 maxScaled = wrap(type(int256).min);

        for (uint256 i; i < n; ++i) {
            scaled[i] = quantities[i] / b;
            if (scaled[i] > maxScaled) {
                maxScaled = scaled[i];
            }
        }

        // Sum exp(scaled_i - maxScaled) — each argument is <= 0
        SD59x18 sumExp = ZERO;
        for (uint256 i; i < n; ++i) {
            sumExp = sumExp + (scaled[i] - maxScaled).exp();
        }

        // C = b * (maxScaled + ln(sumExp))
        c = b * (maxScaled + sumExp.ln());
    }

    /// @notice Compute price of a single outcome (softmax with log-sum-exp trick)
    /// @param quantities Share quantities per outcome
    /// @param b Liquidity parameter
    /// @param outcome Index of outcome to price
    /// @return p Price in [0, 1], SD59x18-encoded
    function price(
        SD59x18[] memory quantities,
        SD59x18 b,
        uint8 outcome
    ) internal pure returns (SD59x18 p) {
        uint256 n = quantities.length;

        // Compute scaled and find max
        SD59x18[] memory scaled = new SD59x18[](n);
        SD59x18 maxScaled = wrap(type(int256).min);

        for (uint256 i; i < n; ++i) {
            scaled[i] = quantities[i] / b;
            if (scaled[i] > maxScaled) {
                maxScaled = scaled[i];
            }
        }

        // p_i = exp(scaled_i - max) / sum(exp(scaled_j - max))
        SD59x18 sumExp = ZERO;
        for (uint256 i; i < n; ++i) {
            sumExp = sumExp + (scaled[i] - maxScaled).exp();
        }

        p = (scaled[outcome] - maxScaled).exp() / sumExp;
    }

    /// @notice Compute all prices at once (single pass, avoids redundant computation)
    /// @return prices Array of prices summing to ~1.0
    function allPrices(
        SD59x18[] memory quantities,
        SD59x18 b
    ) internal pure returns (SD59x18[] memory prices) {
        uint256 n = quantities.length;
        prices = new SD59x18[](n);

        // Compute scaled and find max
        SD59x18[] memory scaled = new SD59x18[](n);
        SD59x18 maxScaled = wrap(type(int256).min);

        for (uint256 i; i < n; ++i) {
            scaled[i] = quantities[i] / b;
            if (scaled[i] > maxScaled) {
                maxScaled = scaled[i];
            }
        }

        // Compute exp values and sum
        SD59x18 sumExp = ZERO;
        SD59x18[] memory expVals = new SD59x18[](n);

        for (uint256 i; i < n; ++i) {
            expVals[i] = (scaled[i] - maxScaled).exp();
            sumExp = sumExp + expVals[i];
        }

        // Normalize
        for (uint256 i; i < n; ++i) {
            prices[i] = expVals[i] / sumExp;
        }
    }

    /// @notice Compute cost of a trade: C(q_after) - C(q_before)
    /// @param quantities Current quantity vector
    /// @param b Liquidity parameter
    /// @param outcome Which outcome to trade
    /// @param amount Shares (SD59x18). Positive = buy, negative = sell.
    /// @return delta Cost delta. Positive = user pays, negative = user receives.
    function tradeCost(
        SD59x18[] memory quantities,
        SD59x18 b,
        uint8 outcome,
        SD59x18 amount
    ) internal pure returns (SD59x18 delta) {
        SD59x18 costBefore = cost(quantities, b);

        // Deep copy and apply trade
        uint256 n = quantities.length;
        SD59x18[] memory newQ = new SD59x18[](n);
        for (uint256 i; i < n; ++i) {
            newQ[i] = quantities[i];
        }
        newQ[outcome] = newQ[outcome] + amount;

        SD59x18 costAfter = cost(newQ, b);
        delta = costAfter - costBefore;
    }

    /// @notice Maximum possible loss = b * ln(n). Required seed deposit for solvency.
    /// @param b Liquidity parameter
    /// @param numOutcomes Number of outcomes
    /// @return loss SD59x18-encoded max loss
    function maxLoss(SD59x18 b, uint8 numOutcomes) internal pure returns (SD59x18 loss) {
        loss = b * convert(int256(uint256(numOutcomes))).ln();
    }

    /// @notice Linear interpolation of b from bMax to bMin over market lifetime
    /// @return b Current liquidity parameter
    function dynamicB(
        SD59x18 bMax,
        SD59x18 bMin,
        uint64 openTimestamp,
        uint64 closeTimestamp,
        uint64 currentTimestamp
    ) internal pure returns (SD59x18 b) {
        if (currentTimestamp <= openTimestamp) return bMax;
        if (currentTimestamp >= closeTimestamp) return bMin;

        uint256 elapsed = uint256(currentTimestamp - openTimestamp);
        uint256 duration = uint256(closeTimestamp - openTimestamp);

        // b = bMax - (bMax - bMin) * elapsed / duration
        // Use raw arithmetic to avoid precision issues with SD59x18 division
        SD59x18 range = bMax - bMin;
        int256 decay = (range.unwrap() * int256(elapsed)) / int256(duration);
        b = bMax - wrap(decay);
    }

    /// @notice Compute exit friction in basis points. Decays linearly from max to 0.
    /// @return bps Current friction in basis points
    function frictionBps(
        uint16 maxFrictionBps_,
        uint64 openTimestamp,
        uint64 closeTimestamp,
        uint64 currentTimestamp
    ) internal pure returns (uint16 bps) {
        if (currentTimestamp >= closeTimestamp) return 0;
        if (currentTimestamp <= openTimestamp) return maxFrictionBps_;

        uint256 remaining = uint256(closeTimestamp - currentTimestamp);
        uint256 duration = uint256(closeTimestamp - openTimestamp);

        bps = uint16((uint256(maxFrictionBps_) * remaining) / duration);
    }

    /// @notice Convert SD59x18 (18 decimals) to USDC (6 decimals), rounding down
    /// @param value SD59x18-encoded value (must be non-negative)
    /// @return usdcAmount Value in 6 decimal places
    function toUSDC(SD59x18 value) internal pure returns (uint256 usdcAmount) {
        int256 raw = value.unwrap();
        require(raw >= 0, "LMSRMath: negative USDC");
        usdcAmount = uint256(raw) / 1e12;
    }

    /// @notice Convert SD59x18 to USDC with ceiling rounding (user pays more)
    function toUSDCCeil(SD59x18 value) internal pure returns (uint256 usdcAmount) {
        int256 raw = value.unwrap();
        require(raw >= 0, "LMSRMath: negative USDC");
        uint256 uraw = uint256(raw);
        usdcAmount = uraw / 1e12;
        if (uraw % 1e12 > 0) usdcAmount += 1;
    }

    /// @notice Convert USDC (6 decimals) to SD59x18 (18 decimals)
    function fromUSDC(uint256 usdcAmount) internal pure returns (SD59x18 value) {
        value = wrap(int256(usdcAmount) * 1e12);
    }
}
