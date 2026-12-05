// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Minimal ERC-4337 / EIP-1271 Smart Account powered by Helium Airship's
///         formally verified RIP-7212 P-256 Passkey Stylus precompile (`p256_passkey.wasm`, 2,123 B Brotli).
contract PasskeyAccount {
    bytes4 public constant EIP1271_MAGIC = 0x1626ba7e;
    bytes4 public constant VERIFY_P256_SELECTOR = 0x25600004;

    address public immutable p256Verifier;
    uint256 public immutable ownerQx;
    uint256 public immutable ownerQy;
    uint256 public nonce;

    event Executed(address indexed target, uint256 value, uint256 nonce);

    error InvalidPasskeySignature();
    error InvalidNonce();
    error CallFailed();

    constructor(address _p256Verifier, uint256 _qx, uint256 _qy) {
        p256Verifier = _p256Verifier;
        ownerQx = _qx;
        ownerQy = _qy;
    }

    function _verifyP256(bytes32 hash, uint256 r, uint256 s) internal view returns (bool) {
        (bool ok, bytes memory ret) = p256Verifier.staticcall(
            abi.encodeWithSelector(VERIFY_P256_SELECTOR, hash, r, s, ownerQx, ownerQy)
        );
        return ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1;
    }

    /// @notice EIP-1271 signature validation for WebAuthn Passkeys (`sig = abi.encode(r, s)`).
    function isValidSignature(bytes32 hash, bytes calldata sig) external view returns (bytes4) {
        if (sig.length != 64) return 0xffffffff;
        (uint256 r, uint256 s) = abi.decode(sig, (uint256, uint256));
        return _verifyP256(hash, r, s) ? EIP1271_MAGIC : bytes4(0xffffffff);
    }

    /// @notice Execute an arbitrary call authorized by a Touch ID / Face ID P-256 Passkey signature.
    function executeWithPasskey(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 expectedNonce,
        uint256 r,
        uint256 s
    ) external returns (bytes memory result) {
        if (expectedNonce != nonce) revert InvalidNonce();
        bytes32 digest = keccak256(abi.encode(block.chainid, address(this), target, value, keccak256(data), expectedNonce));
        if (!_verifyP256(digest, r, s)) revert InvalidPasskeySignature();
        unchecked { nonce = expectedNonce + 1; }
        bool ok;
        (ok, result) = target.call{value: value}(data);
        if (!ok) revert CallFailed();
        emit Executed(target, value, expectedNonce);
    }

    receive() external payable {}
}
