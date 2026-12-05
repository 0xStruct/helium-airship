// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Interface to Helium Airship's Lean-verified `stylus_intent_policy.wasm` (1,156 B Brotli).
interface INearIntentPolicy {
    function verifySwapIntent(
        uint256 minOut,
        uint256 actualOut,
        uint256 deadline,
        uint256 nowTs,
        uint256 feeBps,
        uint256 maxFeeBps
    ) external view returns (uint256);

    function solverNetPayout(uint256 actualOut, uint256 feeBps) external view returns (uint256);
}

/// @title IntentSettlementVault — Destination Vault for NEAR Intents & Chain Signatures on Arbitrum / Robinhood Chain
/// @notice Settles cross-chain intents by verifying:
///   1) User/MPC signature via Helium `ed25519_precompile.wasm` (RFC 8032) OR `p256_passkey.wasm` (RIP-7212),
///   2) Slippage, deadline, and fee bounds via `stylus_intent_policy.wasm` (bit-identical twin of `near_intent_policy.wasm`),
///   3) Replay protection per `intentId`, crediting `solverNetPayout` to user and `actualOut - net` to solver.
contract IntentSettlementVault {
    address public immutable intentPolicy;
    address public immutable ed25519Precompile;
    address public immutable p256Precompile;

    mapping(bytes32 => bool) public settledIntents;
    mapping(address => uint256) public balances;

    event IntentSettled(bytes32 indexed intentId, address indexed recipient, address indexed solver, uint256 userNet, uint256 solverFee);

    constructor(address _intentPolicy, address _ed25519Precompile, address _p256Precompile) {
        intentPolicy = _intentPolicy;
        ed25519Precompile = _ed25519Precompile;
        p256Precompile = _p256Precompile;
    }

    function _callPolicyVerify(
        uint256 minOut,
        uint256 actualOut,
        uint256 deadline,
        uint256 nowTs,
        uint256 feeBps,
        uint256 maxFeeBps
    ) internal view returns (bool) {
        (bool ok, bytes memory ret) = intentPolicy.staticcall(
            abi.encodePacked(
                bytes4(0x1e410001),
                abi.encode(minOut, actualOut, deadline, nowTs, feeBps, maxFeeBps)
            )
        );
        return ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1;
    }

    function _callPolicyNetPayout(uint256 actualOut, uint256 feeBps) internal view returns (uint256) {
        (bool ok, bytes memory ret) = intentPolicy.staticcall(
            abi.encodePacked(bytes4(0x1e410004), abi.encode(actualOut, feeBps))
        );
        require(ok && ret.length == 32, "IntentVault: net payout call failed");
        return abi.decode(ret, (uint256));
    }

    /// @notice Settle a NEAR Ed25519-signed cross-chain swap intent on Arbitrum / Robinhood Chain.
    function settleEd25519Intent(
        bytes32 intentId,
        address recipient,
        uint256 minOut,
        uint256 actualOut,
        uint256 deadline,
        uint256 feeBps,
        uint256 maxFeeBps,
        bytes32 pubkey32,
        bytes32 sigR32,
        bytes32 sigS32
    ) external {
        require(!settledIntents[intentId], "IntentVault: intent already settled");
        require(
            _callPolicyVerify(minOut, actualOut, deadline, block.timestamp, feeBps, maxFeeBps),
            "IntentVault: policy rejected intent"
        );

        bytes memory msgBytes = abi.encodePacked(intentId, recipient, minOut, deadline, maxFeeBps);
        (bool ok, bytes memory ret) = ed25519Precompile.staticcall(
            abi.encodePacked(bytes4(0xed255195), pubkey32, sigR32, sigS32, msgBytes)
        );
        require(ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1, "IntentVault: invalid Ed25519 sig");

        settledIntents[intentId] = true;
        uint256 userNet = _callPolicyNetPayout(actualOut, feeBps);
        uint256 solverFee = actualOut - userNet;
        balances[recipient] += userNet;
        balances[msg.sender] += solverFee;
        emit IntentSettled(intentId, recipient, msg.sender, userNet, solverFee);
    }

    /// @notice Settle a WebAuthn Passkey (P-256) signed cross-chain swap intent.
    function settlePasskeyIntent(
        bytes32 intentId,
        address recipient,
        uint256 minOut,
        uint256 actualOut,
        uint256 deadline,
        uint256 feeBps,
        uint256 maxFeeBps,
        uint256 r,
        uint256 s,
        uint256 qx,
        uint256 qy
    ) external {
        require(!settledIntents[intentId], "IntentVault: intent already settled");
        require(
            _callPolicyVerify(minOut, actualOut, deadline, block.timestamp, feeBps, maxFeeBps),
            "IntentVault: policy rejected intent"
        );

        bytes32 digest = sha256(abi.encodePacked(intentId, recipient, minOut, deadline, maxFeeBps));
        (bool ok, bytes memory ret) = p256Precompile.staticcall(
            abi.encodePacked(bytes4(0x25600004), digest, r, s, qx, qy)
        );
        require(ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1, "IntentVault: invalid P-256 passkey sig");

        settledIntents[intentId] = true;
        uint256 userNet = _callPolicyNetPayout(actualOut, feeBps);
        uint256 solverFee = actualOut - userNet;
        balances[recipient] += userNet;
        balances[msg.sender] += solverFee;
        emit IntentSettled(intentId, recipient, msg.sender, userNet, solverFee);
    }
}
