// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {StableCoin} from "./StableCoin.sol";
import {MockPriceFeed} from "./MockPriceFeed.sol";

/// @title StableCoinEngine
/// @notice Collateral-backed stablecoin vault. Users deposit ETH as
///         collateral and mint sUSD against it, keeping at least a 150%
///         collateral ratio. 1 sUSD is intended to track $1, so debt is
///         measured directly in USD.
///
///         Health factor (scaled by 1e18):
///             HF = (collateralValueUsd * 100 / 150) / debt
///         HF >= 1e18 means the position is safe (>= 150% collateralized).
///         Below that, anyone may liquidate: the liquidator burns sUSD to
///         repay (part of) the debt and receives the equivalent ETH plus a
///         10% liquidation bonus.
///
///         All amounts use 1e18 scaling: ETH amounts, USD values, sUSD debt
///         and the price feed are all 18-decimal fixed point.
contract StableCoinEngine {
    /// @notice Minimum collateral ratio, in percent (150% = $150 of ETH
    ///         collateral for every $100 of sUSD debt).
    uint256 public constant MIN_COLLATERAL_RATIO = 150;
    /// @notice Extra collateral a liquidator receives, in percent.
    uint256 public constant LIQUIDATION_BONUS = 10;
    uint256 public constant PRECISION = 1e18;
    uint256 public constant MIN_HEALTH_FACTOR = 1e18;

    StableCoin public immutable stableCoin;
    MockPriceFeed public immutable priceFeed;

    /// @notice ETH collateral deposited per user (wei).
    mapping(address => uint256) private s_collateralDeposited;
    /// @notice sUSD debt minted per user (1e18 = 1 sUSD = $1 of debt).
    mapping(address => uint256) private s_debt;

    bool private s_locked;

    event CollateralDeposited(address indexed user, uint256 amount);
    event CollateralWithdrawn(address indexed user, uint256 amount);
    event StableCoinMinted(address indexed user, uint256 amount);
    event StableCoinBurned(address indexed user, uint256 amount);
    event Liquidated(
        address indexed user, address indexed liquidator, uint256 debtCovered, uint256 collateralSeized
    );

    error ZeroAmount();
    error ZeroAddress();
    error InsufficientCollateral();
    error InsufficientDebt();
    error HealthFactorTooLow(uint256 healthFactor);
    error HealthFactorOk();
    error TransferFailed();
    error ReentrantCall();

    modifier nonReentrant() {
        if (s_locked) revert ReentrantCall();
        s_locked = true;
        _;
        s_locked = false;
    }

    constructor(address stableCoin_, address priceFeed_) {
        if (stableCoin_ == address(0) || priceFeed_ == address(0)) revert ZeroAddress();
        stableCoin = StableCoin(stableCoin_);
        priceFeed = MockPriceFeed(priceFeed_);
    }

    // ------------------------------------------------------------------
    // Deposit / mint
    // ------------------------------------------------------------------

    /// @notice Deposit ETH as collateral.
    function depositCollateral() public payable nonReentrant {
        if (msg.value == 0) revert ZeroAmount();
        s_collateralDeposited[msg.sender] += msg.value;
        emit CollateralDeposited(msg.sender, msg.value);
    }

    /// @notice Mint sUSD against already-deposited collateral. Reverts if
    ///         the resulting health factor would drop below 1 (i.e. the
    ///         collateral ratio would fall under 150%).
    function mintStableCoin(uint256 amount) public nonReentrant {
        if (amount == 0) revert ZeroAmount();
        s_debt[msg.sender] += amount;
        _revertIfHealthFactorTooLow(msg.sender);
        stableCoin.mint(msg.sender, amount);
        emit StableCoinMinted(msg.sender, amount);
    }

    /// @notice Deposit ETH and mint sUSD in a single transaction.
    function depositCollateralAndMint(uint256 amountToMint) external payable {
        depositCollateral();
        mintStableCoin(amountToMint);
    }

    // ------------------------------------------------------------------
    // Burn / withdraw
    // ------------------------------------------------------------------

    /// @notice Repay debt by burning sUSD. Caller must approve the engine to
    ///         spend their sUSD first.
    function burnStableCoin(uint256 amount) public nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (s_debt[msg.sender] < amount) revert InsufficientDebt();
        s_debt[msg.sender] -= amount;
        stableCoin.burn(msg.sender, amount);
        emit StableCoinBurned(msg.sender, amount);
    }

    /// @notice Withdraw ETH collateral. Reverts if the withdrawal would push
    ///         the health factor below 1.
    function withdrawCollateral(uint256 amount) public nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (s_collateralDeposited[msg.sender] < amount) revert InsufficientCollateral();
        s_collateralDeposited[msg.sender] -= amount;
        _revertIfHealthFactorTooLow(msg.sender);
        emit CollateralWithdrawn(msg.sender, amount);
        (bool success,) = payable(msg.sender).call{value: amount}("");
        if (!success) revert TransferFailed();
    }

    /// @notice Burn sUSD and withdraw collateral in a single transaction.
    function burnAndWithdrawCollateral(uint256 burnAmount, uint256 collateralAmount) external {
        burnStableCoin(burnAmount);
        withdrawCollateral(collateralAmount);
    }

    // ------------------------------------------------------------------
    // Liquidation
    // ------------------------------------------------------------------

    /// @notice Liquidate an undercollateralized position (health factor < 1).
    ///         The liquidator burns `debtToCover` of their own sUSD (approve
    ///         the engine first) and receives ETH worth that amount plus a
    ///         10% bonus. Seizure is capped at the user's remaining
    ///         collateral if the position is deeply underwater.
    function liquidate(address user, uint256 debtToCover) external nonReentrant {
        if (debtToCover == 0) revert ZeroAmount();
        if (getHealthFactor(user) >= MIN_HEALTH_FACTOR) revert HealthFactorOk();
        if (s_debt[user] < debtToCover) revert InsufficientDebt();

        uint256 ethForDebt = getEthAmountFromUsd(debtToCover);
        uint256 bonus = (ethForDebt * LIQUIDATION_BONUS) / 100;
        uint256 collateralToSeize = ethForDebt + bonus;
        if (collateralToSeize > s_collateralDeposited[user]) {
            collateralToSeize = s_collateralDeposited[user];
        }

        s_debt[user] -= debtToCover;
        s_collateralDeposited[user] -= collateralToSeize;

        stableCoin.burn(msg.sender, debtToCover);
        emit Liquidated(user, msg.sender, debtToCover, collateralToSeize);

        (bool success,) = payable(msg.sender).call{value: collateralToSeize}("");
        if (!success) revert TransferFailed();
    }

    // ------------------------------------------------------------------
    // Views / math
    // ------------------------------------------------------------------

    /// @notice USD value (1e18 scaled) of an ETH amount at the feed price.
    function getUsdValue(uint256 ethAmount) public view returns (uint256) {
        return (ethAmount * priceFeed.getPrice()) / PRECISION;
    }

    /// @notice ETH amount (wei) worth a given USD amount (1e18 scaled).
    function getEthAmountFromUsd(uint256 usdAmount) public view returns (uint256) {
        return (usdAmount * PRECISION) / priceFeed.getPrice();
    }

    function getCollateralBalance(address user) external view returns (uint256) {
        return s_collateralDeposited[user];
    }

    function getDebt(address user) external view returns (uint256) {
        return s_debt[user];
    }

    function getCollateralValue(address user) public view returns (uint256) {
        return getUsdValue(s_collateralDeposited[user]);
    }

    /// @notice (total sUSD debt, collateral value in USD) for a user.
    function getAccountInformation(address user)
        external
        view
        returns (uint256 totalDebt, uint256 collateralValueUsd)
    {
        return (s_debt[user], getCollateralValue(user));
    }

    /// @notice Health factor scaled by 1e18; >= 1e18 is safe. A user with no
    ///         debt has an infinite (max) health factor.
    function getHealthFactor(address user) public view returns (uint256) {
        return calculateHealthFactor(s_debt[user], getCollateralValue(user));
    }

    function calculateHealthFactor(uint256 debt, uint256 collateralValueUsd) public pure returns (uint256) {
        if (debt == 0) return type(uint256).max;
        // Collateral that "counts" towards backing the debt at a 150% ratio.
        uint256 adjustedCollateral = (collateralValueUsd * 100) / MIN_COLLATERAL_RATIO;
        return (adjustedCollateral * PRECISION) / debt;
    }

    /// @notice Most sUSD a user can mint right now without breaking the
    ///         150% ratio: maxDebt = collateralValue * 100 / 150.
    function getMaxMintable(address user) external view returns (uint256) {
        uint256 maxDebt = (getCollateralValue(user) * 100) / MIN_COLLATERAL_RATIO;
        if (s_debt[user] >= maxDebt) return 0;
        return maxDebt - s_debt[user];
    }

    function _revertIfHealthFactorTooLow(address user) internal view {
        uint256 healthFactor = getHealthFactor(user);
        if (healthFactor < MIN_HEALTH_FACTOR) {
            revert HealthFactorTooLow(healthFactor);
        }
    }
}
