// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/PasskeyAccount.sol";
import "../src/Ed25519BridgeVerifier.sol";
import "../src/RobinhoodStockVault.sol";
import "../src/IntentSettlementVault.sol";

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

    function testIntentSettlementVaultEd25519AndPasskey() external {
        MockIntentPolicy policy = new MockIntentPolicy();
        MockCryptoVerifier ed = new MockCryptoVerifier();
        MockCryptoVerifier p256 = new MockCryptoVerifier();
        IntentSettlementVault vault = new IntentSettlementVault(address(policy), address(ed), address(p256));

        // 1. Valid Ed25519 intent settlement (100_000 out at 30 bps -> 99_700 user, 300 solver)
        bytes32 id1 = keccak256("near-intent-1");
        vault.settleEd25519Intent(
            id1, address(0x1111), 95_000, 100_000, block.timestamp + 600, 30, 50,
            bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3))
        );
        require(vault.balances(address(0x1111)) == 99_700, "user net payout mismatch");
        require(vault.balances(address(this)) == 300, "solver fee mismatch");

        // 2. Replay of id1 must revert
        bool reverted = false;
        try vault.settleEd25519Intent(
            id1, address(0x1111), 95_000, 100_000, block.timestamp + 600, 30, 50,
            bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3))
        ) {} catch { reverted = true; }
        require(reverted, "replayed intent must revert");

        // 3. Valid Passkey P-256 intent settlement
        bytes32 id2 = keccak256("passkey-intent-2");
        vault.settlePasskeyIntent(
            id2, address(0x2222), 50_000, 50_000, block.timestamp + 600, 10, 50,
            11, 22, 33, 44
        );
        require(vault.balances(address(0x2222)) == 49_950, "passkey user net mismatch");
    }
}

contract MockIntentPolicy {
    fallback(bytes calldata data) external returns (bytes memory) {
        bytes4 sel = bytes4(data[:4]);
        if (sel == bytes4(0x1e410001)) {
            (uint256 minOut, uint256 actualOut, uint256 deadline, uint256 nowTs, uint256 feeBps, uint256 maxFeeBps) =
                abi.decode(data[4:], (uint256, uint256, uint256, uint256, uint256, uint256));
            uint256 ok = (deadline >= nowTs && actualOut >= minOut && feeBps <= maxFeeBps && maxFeeBps <= 10000) ? 1 : 0;
            return abi.encode(ok);
        }
        if (sel == bytes4(0x1e410004)) {
            (uint256 actualOut, uint256 feeBps) = abi.decode(data[4:], (uint256, uint256));
            uint256 fee = feeBps > 10000 ? actualOut : (actualOut * feeBps) / 10000;
            return abi.encode(actualOut - fee);
        }
        revert("unknown selector");
    }
}
