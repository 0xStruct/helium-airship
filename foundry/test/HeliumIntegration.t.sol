// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/PasskeyAccount.sol";
import "../src/Ed25519BridgeVerifier.sol";

/// @notice Minimal mock for local `forge test` when Stylus precompiles are not present in revm.
contract MockCryptoVerifier {
    bool public accept = true;
    function setAccept(bool v) external { accept = v; }
    fallback(bytes calldata) external returns (bytes memory) {
        return abi.encode(accept ? uint256(1) : uint256(0));
    }
}

contract MockBreaker is IHeliumCircuitBreaker {
    uint256 public supply;
    uint256 public cap = 1_000_000;
    mapping(uint256 => bool) public used;
    function checkAndRecordMint(uint256 nonce, uint256 amount) external {
        require(!used[nonce], "replay");
        require(supply + amount <= cap, "cap");
        used[nonce] = true;
        supply += amount;
    }
}

contract CounterTarget {
    uint256 public count;
    function inc() external { count += 1; }
}

contract HeliumIntegrationTest {
    function testPasskeyAccountExecutionAndReplayProtection() external {
        MockCryptoVerifier p256 = new MockCryptoVerifier();
        PasskeyAccount acct = new PasskeyAccount(address(p256), 1, 2);
        CounterTarget target = new CounterTarget();

        // 1. Valid EIP-1271 check
        bytes4 magic = acct.isValidSignature(keccak256("hello"), abi.encode(uint256(11), uint256(22)));
        require(magic == acct.EIP1271_MAGIC(), "EIP-1271 must return magic");

        // 2. Valid passkey execution increments target and nonce
        acct.executeWithPasskey(address(target), 0, abi.encodeWithSelector(CounterTarget.inc.selector), 0, 11, 22);
        require(target.count() == 1, "target count must be 1");
        require(acct.nonce() == 1, "nonce must increment");

        // 3. Replay with nonce 0 must revert
        bool reverted = false;
        try acct.executeWithPasskey(address(target), 0, abi.encodeWithSelector(CounterTarget.inc.selector), 0, 11, 22) {
        } catch {
            reverted = true;
        }
        require(reverted, "replayed nonce must revert");

        // 4. Invalid signature must revert
        p256.setAccept(false);
        reverted = false;
        try acct.executeWithPasskey(address(target), 0, abi.encodeWithSelector(CounterTarget.inc.selector), 1, 11, 22) {
        } catch {
            reverted = true;
        }
        require(reverted, "invalid passkey sig must revert");
    }

    function testEd25519BridgeVerifierSettlementAndGuardrail() external {
        MockCryptoVerifier ed = new MockCryptoVerifier();
        MockBreaker cb = new MockBreaker();
        Ed25519BridgeVerifier bridge = new Ed25519BridgeVerifier(address(ed), address(cb), bytes32(uint256(0xBEEF)));

        // 1. Valid NEAR/Stellar Ed25519 bridge settlement
        bridge.settleFromEd25519Chain(397, 1, address(0xCAFE), 50_000, bytes32(uint256(1)), bytes32(uint256(2)));
        require(bridge.balances(address(0xCAFE)) == 50_000, "balance must credit");

        // 2. Replay of nonce 1 must revert via CircuitBreaker
        bool reverted = false;
        try bridge.settleFromEd25519Chain(397, 1, address(0xCAFE), 50_000, bytes32(uint256(1)), bytes32(uint256(2))) {
        } catch {
            reverted = true;
        }
        require(reverted, "replay must revert");

        // 3. Invalid Ed25519 signature must revert
        ed.setAccept(false);
        reverted = false;
        try bridge.settleFromEd25519Chain(397, 2, address(0xCAFE), 10_000, bytes32(uint256(1)), bytes32(uint256(2))) {
        } catch {
            reverted = true;
        }
        require(reverted, "invalid ed25519 sig must revert");
    }
}
