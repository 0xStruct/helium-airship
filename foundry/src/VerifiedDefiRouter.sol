// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../../contracts/CircuitBreaker/GuardedBridge.sol";

interface IVerifiedAmmMath {
    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut, uint256 feeBps) external view returns (uint256);
    function getAmountIn(uint256 amountOut, uint256 reserveIn, uint256 reserveOut, uint256 feeBps) external view returns (uint256);
}

interface IVerifiedVaultMath {
    function convertToShares(uint256 assets, uint256 totalAssets, uint256 totalSupply) external view returns (uint256);
    function convertToAssets(uint256 shares, uint256 totalAssets, uint256 totalSupply) external view returns (uint256);
}

interface IVerifiedPoseidon {
    function poseidonHash2(uint256 left, uint256 right) external view returns (uint256);
}

/// @notice Drop-in Solidity router calling Helium-verified Stylus contracts.
contract VerifiedDefiRouter {
    IVerifiedAmmMath public immutable amm;
    IVerifiedVaultMath public immutable vault;
    IVerifiedPoseidon public immutable poseidon;

    constructor(address amm_, address vault_, address poseidon_) {
        amm = IVerifiedAmmMath(amm_);
        vault = IVerifiedVaultMath(vault_);
        poseidon = IVerifiedPoseidon(poseidon_);
    }

    function quoteSwap(uint256 amountIn, uint256 rIn, uint256 rOut, uint256 feeBps) external view returns (uint256) {
        return amm.getAmountOut(amountIn, rIn, rOut, feeBps);
    }

    function quoteShares(uint256 assets, uint256 totalAssets, uint256 totalSupply) external view returns (uint256) {
        return vault.convertToShares(assets, totalAssets, totalSupply);
    }

    function hashPair(uint256 left, uint256 right) external view returns (uint256) {
        return poseidon.poseidonHash2(left, right);
    }
}
