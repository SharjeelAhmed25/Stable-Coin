// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngine} from "../src/StableCoinEngine.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";

contract StableCoinTest is Test {
    StableCoin internal stableCoin;
    StableCoinEngine internal engine;
    MockPriceFeed internal priceFeed;

    address internal user = makeAddr("user");
    address internal liquidator = makeAddr("liquidator");

    uint256 internal constant ETH_PRICE = 2000e18; // $2,000 / ETH
    uint256 internal constant COLLATERAL = 10 ether; // worth $20,000
    uint256 internal constant MINT_AMOUNT = 10_000e18; // $10,000 of sUSD (200% ratio)

    function setUp() public {
        priceFeed = new MockPriceFeed(ETH_PRICE);
        stableCoin = new StableCoin();
        engine = new StableCoinEngine(address(stableCoin), address(priceFeed));
        stableCoin.setEngine(address(engine));

        vm.deal(user, 100 ether);
        vm.deal(liquidator, 100 ether);
    }

    /// @dev User deposits 10 ETH ($20,000) and mints 10,000 sUSD.
    function _depositAndMint() internal {
        vm.startPrank(user);
        engine.depositCollateral{value: COLLATERAL}();
        engine.mintStableCoin(MINT_AMOUNT);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------
    // Deposit & mint
    // ------------------------------------------------------------------

    function testDepositCollateralUpdatesAccount() public {
        vm.prank(user);
        engine.depositCollateral{value: COLLATERAL}();

        assertEq(engine.getCollateralBalance(user), COLLATERAL);
        assertEq(address(engine).balance, COLLATERAL);
        (uint256 debt, uint256 collateralValue) = engine.getAccountInformation(user);
        assertEq(debt, 0);
        assertEq(collateralValue, 20_000e18);
        // No debt => infinite health factor.
        assertEq(engine.getHealthFactor(user), type(uint256).max);

        vm.prank(user);
        vm.expectRevert(StableCoinEngine.ZeroAmount.selector);
        engine.depositCollateral{value: 0}();
    }

    function testMintWithinLimit() public {
        _depositAndMint();

        assertEq(stableCoin.balanceOf(user), MINT_AMOUNT);
        assertEq(stableCoin.totalSupply(), MINT_AMOUNT);
        assertEq(engine.getDebt(user), MINT_AMOUNT);
        // HF = (20,000 * 100 / 150) / 10,000 = 1.333...
        assertEq(engine.getHealthFactor(user), 1_333_333_333_333_333_333);
    }

    function testMaxMintableCalculation() public {
        vm.prank(user);
        engine.depositCollateral{value: COLLATERAL}();
        // $20,000 collateral at 150% => max debt 20,000 * 100 / 150.
        assertEq(engine.getMaxMintable(user), 13_333_333_333_333_333_333_333);

        vm.prank(user);
        engine.mintStableCoin(MINT_AMOUNT);
        assertEq(engine.getMaxMintable(user), 3_333_333_333_333_333_333_333);
    }

    function testMintBeyondLimitReverts() public {
        vm.startPrank(user);
        engine.depositCollateral{value: COLLATERAL}();
        // 14,000 sUSD would be a ~143% ratio, below the 150% minimum.
        vm.expectRevert(
            abi.encodeWithSelector(
                StableCoinEngine.HealthFactorTooLow.selector, uint256(952_380_952_380_952_380)
            )
        );
        engine.mintStableCoin(14_000e18);
        vm.stopPrank();

        // Minting with no collateral at all also reverts (health factor 0).
        vm.prank(liquidator);
        vm.expectRevert(
            abi.encodeWithSelector(StableCoinEngine.HealthFactorTooLow.selector, uint256(0))
        );
        engine.mintStableCoin(1e18);
    }

    function testDepositAndMintInOneCall() public {
        vm.prank(user);
        engine.depositCollateralAndMint{value: COLLATERAL}(MINT_AMOUNT);

        assertEq(engine.getCollateralBalance(user), COLLATERAL);
        assertEq(stableCoin.balanceOf(user), MINT_AMOUNT);
        assertEq(engine.getDebt(user), MINT_AMOUNT);
    }

    // ------------------------------------------------------------------
    // Burn & withdraw
    // ------------------------------------------------------------------

    function testBurnRepaysDebt() public {
        _depositAndMint();

        vm.startPrank(user);
        stableCoin.approve(address(engine), 4_000e18);
        engine.burnStableCoin(4_000e18);
        vm.stopPrank();

        assertEq(engine.getDebt(user), 6_000e18);
        assertEq(stableCoin.balanceOf(user), 6_000e18);
        assertEq(stableCoin.totalSupply(), 6_000e18);
    }

    function testBurnMoreThanDebtReverts() public {
        _depositAndMint();

        vm.startPrank(user);
        stableCoin.approve(address(engine), MINT_AMOUNT + 1e18);
        vm.expectRevert(StableCoinEngine.InsufficientDebt.selector);
        engine.burnStableCoin(MINT_AMOUNT + 1e18);
        vm.stopPrank();
    }

    function testWithdrawCollateralWhenHealthy() public {
        _depositAndMint();
        uint256 balanceBefore = user.balance;

        // Withdrawing 2 ETH leaves $16,000 backing $10,000 (160% >= 150%).
        vm.prank(user);
        engine.withdrawCollateral(2 ether);

        assertEq(engine.getCollateralBalance(user), 8 ether);
        assertEq(user.balance, balanceBefore + 2 ether);
    }

    function testWithdrawBreakingHealthFactorReverts() public {
        _depositAndMint();

        // Withdrawing 3 ETH leaves $14,000 backing $10,000 (140% < 150%).
        vm.prank(user);
        vm.expectRevert(
            abi.encodeWithSelector(
                StableCoinEngine.HealthFactorTooLow.selector, uint256(933_333_333_333_333_333)
            )
        );
        engine.withdrawCollateral(3 ether);

        // Withdrawing more than was deposited reverts too.
        vm.prank(user);
        vm.expectRevert(StableCoinEngine.InsufficientCollateral.selector);
        engine.withdrawCollateral(COLLATERAL + 1 ether);
    }

    function testBurnAndWithdrawInOneCall() public {
        _depositAndMint();
        uint256 balanceBefore = user.balance;

        vm.startPrank(user);
        stableCoin.approve(address(engine), MINT_AMOUNT);
        engine.burnAndWithdrawCollateral(MINT_AMOUNT, COLLATERAL);
        vm.stopPrank();

        assertEq(engine.getDebt(user), 0);
        assertEq(engine.getCollateralBalance(user), 0);
        assertEq(stableCoin.balanceOf(user), 0);
        assertEq(user.balance, balanceBefore + COLLATERAL);
    }

    // ------------------------------------------------------------------
    // Price feed & conversions
    // ------------------------------------------------------------------

    function testPriceFeedAndConversions() public {
        assertEq(priceFeed.getPrice(), ETH_PRICE);
        (, int256 answer,,,) = priceFeed.latestRoundData();
        assertEq(answer, 2000e8); // Chainlink-style 8 decimals

        assertEq(engine.getUsdValue(1 ether), 2000e18);
        assertEq(engine.getUsdValue(2.5 ether), 5000e18);
        assertEq(engine.getEthAmountFromUsd(2000e18), 1 ether);
        assertEq(engine.getEthAmountFromUsd(1000e18), 0.5 ether);

        priceFeed.setPrice(3000e18);
        assertEq(engine.getUsdValue(1 ether), 3000e18);

        vm.prank(user);
        vm.expectRevert(MockPriceFeed.NotOwner.selector);
        priceFeed.setPrice(1e18);
    }

    // ------------------------------------------------------------------
    // Liquidation
    // ------------------------------------------------------------------

    function testLiquidationAfterPriceDrop() public {
        _depositAndMint(); // 10 ETH, 10,000 sUSD debt at $2,000/ETH

        // ETH crashes to $1,200: collateral is now $12,000 vs $10,000 debt
        // (120% < 150%), health factor = (12,000 * 100 / 150) / 10,000 = 0.8.
        priceFeed.setPrice(1200e18);
        assertEq(engine.getHealthFactor(user), 0.8e18);

        // Liquidator opens their own position to get sUSD: 20 ETH = $24,000
        // collateral, mints 10,000 sUSD, then repays the user's full debt.
        vm.startPrank(liquidator);
        engine.depositCollateral{value: 20 ether}();
        engine.mintStableCoin(MINT_AMOUNT);
        stableCoin.approve(address(engine), MINT_AMOUNT);

        uint256 liquidatorEthBefore = liquidator.balance;
        engine.liquidate(user, MINT_AMOUNT);
        vm.stopPrank();

        // Seized: ETH worth $10,000 at $1,200 = 8.333... ETH, + 10% bonus.
        uint256 expectedSeized = 9_166_666_666_666_666_666;
        assertEq(liquidator.balance, liquidatorEthBefore + expectedSeized);
        assertEq(engine.getDebt(user), 0);
        assertEq(engine.getCollateralBalance(user), COLLATERAL - expectedSeized);
        assertEq(stableCoin.balanceOf(liquidator), 0);
        // Liquidator's own debt is untouched.
        assertEq(engine.getDebt(liquidator), MINT_AMOUNT);
    }

    function testPartialLiquidationImprovesHealthFactor() public {
        _depositAndMint();
        priceFeed.setPrice(1200e18);
        uint256 hfBefore = engine.getHealthFactor(user);

        vm.startPrank(liquidator);
        engine.depositCollateral{value: 20 ether}();
        engine.mintStableCoin(5_000e18);
        stableCoin.approve(address(engine), 5_000e18);
        engine.liquidate(user, 5_000e18);
        vm.stopPrank();

        assertEq(engine.getDebt(user), 5_000e18);
        assertGt(engine.getHealthFactor(user), hfBefore);
    }

    function testLiquidateHealthyPositionReverts() public {
        _depositAndMint();

        vm.prank(liquidator);
        vm.expectRevert(StableCoinEngine.HealthFactorOk.selector);
        engine.liquidate(user, 1_000e18);
    }

    // ------------------------------------------------------------------
    // Token access control & ERC20 behaviour
    // ------------------------------------------------------------------

    function testOnlyEngineCanMintAndBurn() public {
        vm.prank(user);
        vm.expectRevert(StableCoin.NotEngine.selector);
        stableCoin.mint(user, 1e18);

        _depositAndMint();
        vm.prank(user);
        vm.expectRevert(StableCoin.NotEngine.selector);
        stableCoin.burn(user, 1e18);
    }

    function testErc20TransferAndTransferFrom() public {
        _depositAndMint();

        vm.prank(user);
        stableCoin.transfer(liquidator, 1_000e18);
        assertEq(stableCoin.balanceOf(liquidator), 1_000e18);
        assertEq(stableCoin.balanceOf(user), 9_000e18);

        vm.prank(liquidator);
        stableCoin.approve(user, 400e18);
        vm.prank(user);
        stableCoin.transferFrom(liquidator, user, 400e18);
        assertEq(stableCoin.balanceOf(liquidator), 600e18);
        assertEq(stableCoin.allowance(liquidator, user), 0);

        vm.prank(user);
        vm.expectRevert(StableCoin.InsufficientAllowance.selector);
        stableCoin.transferFrom(liquidator, user, 1e18);
    }
}
