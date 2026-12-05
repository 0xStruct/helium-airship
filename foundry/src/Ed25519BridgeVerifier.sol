// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IHeliumCircuitBreaker {
    function checkAndRecordMint(uint256 nonce, uint256 amount) external;
}

/// @notice Cross-chain NEAR / Stellar -> Arbitrum Bridge Relayer combining two
///         formally verified Helium Airship Stylus contracts:
///         1. `ed25519_precompile.wasm` (RFC 8032 SHA-512 + decompression, 3,382 B Brotli)
///         2. `circuit_breaker.wasm` (supply cap + rolling window + replay guardrail, 921 B Brotli)
contract Ed25519BridgeVerifier {
    bytes4 public constant VERIFY_ED25519_SELECTOR = 0xed255195;

    address public immutable ed25519Precompile;
    IHeliumCircuitBreaker public immutable circuitBreaker;
    bytes32 public immutable trustedAuthorityPubkey;

    mapping(address => uint256) public balances;

    event BridgeSettled(uint64 indexed srcChain, uint64 indexed nonce, address indexed recipient, uint64 amount);

    error InvalidEd25519Signature();

    constructor(address _ed25519Precompile, address _circuitBreaker, bytes32 _authorityPubkey) {
        ed25519Precompile = _ed25519Precompile;
        circuitBreaker = IHeliumCircuitBreaker(_circuitBreaker);
        trustedAuthorityPubkey = _authorityPubkey;
    }

    /// @notice Verify a raw RFC 8032 Ed25519 signature from a NEAR or Stellar authority and settle mint.
    function settleFromEd25519Chain(
        uint64 srcChain,
        uint64 nonce,
        address recipient,
        uint64 amount,
        bytes32 sigR,
        bytes32 sigS
    ) external {
        bytes memory msgBytes = abi.encodePacked(srcChain, uint64(block.chainid), nonce, recipient, amount);
        bytes memory payload = abi.encodePacked(VERIFY_ED25519_SELECTOR, trustedAuthorityPubkey, sigR, sigS, msgBytes);
        (bool ok, bytes memory ret) = ed25519Precompile.staticcall(payload);
        if (!ok || ret.length != 32 || abi.decode(ret, (uint256)) != 1) {
            revert InvalidEd25519Signature();
        }
        // Formally verified supply cap, rolling window limit, and replay protection
        circuitBreaker.checkAndRecordMint(uint256(nonce), uint256(amount));
        balances[recipient] += uint256(amount);
        emit BridgeSettled(srcChain, nonce, recipient, amount);
    }
}
