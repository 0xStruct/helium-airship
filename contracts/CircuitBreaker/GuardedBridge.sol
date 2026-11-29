// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface ICircuitBreaker {
    function checkAndRecordMint(bytes32 nonce, uint256 amount) external;
    function checkAndRecordOutflow(bytes32 nonce, uint256 amount) external;
    function emergencyPause() external;
    function unpause() external;
    function setLimits(uint256 supplyCap, uint256 windowLimit, uint64 windowDuration) external;
    function globalSupply() external view returns (uint256);
    function isPaused() external view returns (bool);
    function remainingWindowCapacity() external view returns (uint256);
}

/// @notice Reference Solidity bridge showing drop-in integration with a
///         formally verified Helium Stylus CircuitBreaker contract.
contract GuardedBridge {
    ICircuitBreaker public immutable breaker;
    address public immutable relayer;

    event BridgedOut(bytes32 indexed nonce, address indexed to, uint256 amount);
    event BridgedIn(bytes32 indexed nonce, address indexed to, uint256 amount);

    error OnlyRelayer();

    constructor(address breaker_, address relayer_) {
        breaker = ICircuitBreaker(breaker_);
        relayer = relayer_;
    }

    function mintFromL1(bytes32 nonce, address to, uint256 amount) external {
        if (msg.sender != relayer) revert OnlyRelayer();
        // Reverts atomically if paused, nonce replayed, or supplyCap exceeded
        breaker.checkAndRecordMint(nonce, amount);
        // ... mint wrapped asset to `to` ...
        emit BridgedIn(nonce, to, amount);
    }

    function withdrawToL1(bytes32 nonce, address to, uint256 amount) external {
        if (msg.sender != relayer) revert OnlyRelayer();
        // Reverts atomically if paused, nonce replayed, or sliding-window limit exceeded
        breaker.checkAndRecordOutflow(nonce, amount);
        // ... release / burn asset ...
        emit BridgedOut(nonce, to, amount);
    }
}
