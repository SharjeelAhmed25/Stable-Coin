// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {StableCoin} from "../src/StableCoin.sol";
import {StableCoinEngine} from "../src/StableCoinEngine.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";

/// @notice Deploys the price feed ($2,000/ETH), the sUSD token and the
///         engine, then wires the engine into the token so only it can
///         mint/burn.
contract Deploy is Script {
    function run() external returns (StableCoin, StableCoinEngine, MockPriceFeed) {
        vm.startBroadcast();

        MockPriceFeed priceFeed = new MockPriceFeed(2000e18);
        StableCoin stableCoin = new StableCoin();
        StableCoinEngine engine = new StableCoinEngine(address(stableCoin), address(priceFeed));
        stableCoin.setEngine(address(engine));

        vm.stopBroadcast();

        console.log("MockPriceFeed:   ", address(priceFeed));
        console.log("StableCoin:      ", address(stableCoin));
        console.log("StableCoinEngine:", address(engine));

        return (stableCoin, engine, priceFeed);
    }
}
