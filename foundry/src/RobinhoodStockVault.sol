// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRobinhoodStockGuard {
    function canMintStock(uint256 currentSupply, uint256 mintAmount, uint256 custodialShares, uint256 marketHalted) external view returns (uint256);
    function checkOraclePrice(uint256 price, uint256 prevPrice, uint256 updatedAt, uint256 nowTs, uint256 maxStaleSecs, uint256 maxDevBps) external view returns (uint256);
    function maxBorrowableAgainstStock(uint256 shares, uint256 oraclePrice, uint256 ltvBps, uint256 marketHalted) external view returns (uint256);
    function dividendPayout(uint256 userShares, uint256 totalDividendPool, uint256 totalShares) external view returns (uint256);
    function applyStockSplit(uint256 shares, uint256 splitNum, uint256 splitDen) external view returns (uint256);
}

/// @notice Robinhood Airship Flagship Vault for 24/7 Tokenized Equities on Robinhood Chain (Arbitrum Orbit).
///         Composes Helium's formally verified Stylus contracts:
///         - `robinhood_stock_guard.wasm` (1,176 B Brotli): 1:1 custody, Chainlink LULD oracle, LTV, dividends, splits
///         - `p256_passkey.wasm` (2,123 B Brotli): Face ID / Touch ID RIP-7212 self-custody authorization
contract RobinhoodStockVault {
    bytes4 public constant VERIFY_P256_SELECTOR = 0x25600004;

    IRobinhoodStockGuard public immutable stockGuard;
    address public immutable p256Verifier;
    address public immutable custodian;

    uint256 public totalSupply;
    uint256 public custodialShares;
    uint256 public lastOraclePrice;
    uint256 public lastOracleTs;
    uint256 public marketHalted; // 0 = trading, 1 = halted
    uint256 public maxStaleSecs = 300;
    uint256 public maxDevBps = 1000; // 10% LULD circuit-breaker band
    uint256 public ltvBps = 6000;    // 60% conservative equity LTV

    mapping(address => uint256) public sharesOf;
    mapping(address => uint256) public debtOf;

    error Unauthorized();
    error CustodyOrHaltViolation();
    error OracleLuldOrStaleViolation();
    error ExceedsLtv();
    error InvalidPasskey();

    constructor(address _stockGuard, address _p256Verifier, address _custodian, uint256 _initPrice) {
        stockGuard = IRobinhoodStockGuard(_stockGuard);
        p256Verifier = _p256Verifier;
        custodian = _custodian;
        lastOraclePrice = _initPrice;
        lastOracleTs = block.timestamp;
    }

    function setMarketHalted(uint256 halted) external {
        if (msg.sender != custodian) revert Unauthorized();
        marketHalted = halted;
    }

    function updateCustodialShares(uint256 newCustodialShares) external {
        if (msg.sender != custodian) revert Unauthorized();
        custodialShares = newCustodialShares;
    }

    function updateOraclePrice(uint256 newPrice, uint256 updatedAt) external {
        if (msg.sender != custodian) revert Unauthorized();
        if (stockGuard.checkOraclePrice(newPrice, lastOraclePrice, updatedAt, block.timestamp, maxStaleSecs, maxDevBps) != 1) {
            revert OracleLuldOrStaleViolation();
        }
        lastOraclePrice = newPrice;
        lastOracleTs = updatedAt;
    }

    function mintStock(address to, uint256 amount) external {
        if (msg.sender != custodian) revert Unauthorized();
        if (stockGuard.canMintStock(totalSupply, amount, custodialShares, marketHalted) != 1) {
            revert CustodyOrHaltViolation();
        }
        totalSupply += amount;
        sharesOf[to] += amount;
    }

    function borrowAgainstStockWithPasskey(
        address borrower,
        uint256 borrowUsd,
        uint256 r,
        uint256 s,
        uint256 qx,
        uint256 qy
    ) external {
        bytes32 digest = keccak256(abi.encode(block.chainid, address(this), borrower, borrowUsd, debtOf[borrower]));
        (bool ok, bytes memory ret) = p256Verifier.staticcall(
            abi.encodeWithSelector(VERIFY_P256_SELECTOR, digest, r, s, qx, qy)
        );
        if (!ok || ret.length != 32 || abi.decode(ret, (uint256)) != 1) revert InvalidPasskey();

        uint256 maxBorrow = stockGuard.maxBorrowableAgainstStock(sharesOf[borrower], lastOraclePrice, ltvBps, marketHalted);
        if (debtOf[borrower] + borrowUsd > maxBorrow) revert ExceedsLtv();
        debtOf[borrower] += borrowUsd;
    }

    function previewDividend(address user, uint256 totalDividendPool) external view returns (uint256) {
        return stockGuard.dividendPayout(sharesOf[user], totalDividendPool, totalSupply);
    }
}
