// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title MockPriceFeed
/// @notice Stand-in for a Chainlink ETH/USD feed. The price is stored scaled
///         by 1e18 (e.g. $2,000/ETH is 2000e18) and can be changed by the
///         owner, which is how the tests simulate a price crash and trigger
///         liquidations. `latestRoundData` mirrors the Chainlink interface
///         (answer scaled by 1e8) for familiarity.
contract MockPriceFeed {
    address public immutable owner;

    /// @notice USD price of 1 ETH, scaled by 1e18.
    uint256 private s_price;
    uint80 private s_roundId;
    uint256 private s_updatedAt;

    event PriceUpdated(uint256 newPrice);

    error NotOwner();
    error ZeroPrice();

    constructor(uint256 initialPrice) {
        if (initialPrice == 0) revert ZeroPrice();
        owner = msg.sender;
        s_price = initialPrice;
        s_roundId = 1;
        s_updatedAt = block.timestamp;
    }

    /// @notice USD price of 1 ETH, scaled by 1e18 (e.g. 2000e18 = $2,000).
    function getPrice() external view returns (uint256) {
        return s_price;
    }

    /// @notice Chainlink-style accessor; answer is scaled by 1e8.
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (s_roundId, int256(s_price / 1e10), s_updatedAt, s_updatedAt, s_roundId);
    }

    /// @notice Update the price (owner only). In production this would come
    ///         from a decentralized oracle network instead.
    function setPrice(uint256 newPrice) external {
        if (msg.sender != owner) revert NotOwner();
        if (newPrice == 0) revert ZeroPrice();
        s_price = newPrice;
        s_roundId += 1;
        s_updatedAt = block.timestamp;
        emit PriceUpdated(newPrice);
    }
}
