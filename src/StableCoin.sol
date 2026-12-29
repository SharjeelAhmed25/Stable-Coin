// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title StableCoin (sUSD)
/// @notice Minimal ERC20 stable token. Only the StableCoinEngine may mint or
///         burn, so sUSD can only come into existence against collateral that
///         the engine holds, and is destroyed when debt is repaid or a
///         position is liquidated. No OpenZeppelin dependency.
contract StableCoin {
    string public constant name = "Stable USD";
    string public constant symbol = "sUSD";
    uint8 public constant decimals = 18;

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    address public immutable owner;
    /// @notice The only address allowed to mint/burn (the engine).
    address public engine;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner_, address indexed spender, uint256 value);
    event EngineSet(address indexed engine);

    error NotOwner();
    error NotEngine();
    error ZeroAddress();
    error ZeroAmount();
    error InsufficientBalance();
    error InsufficientAllowance();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlyEngine() {
        if (msg.sender != engine) revert NotEngine();
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    /// @notice Point the token at its engine. Called once after deployment
    ///         (the engine needs the token address first, so this breaks the
    ///         circular dependency).
    function setEngine(address engine_) external onlyOwner {
        if (engine_ == address(0)) revert ZeroAddress();
        engine = engine_;
        emit EngineSet(engine_);
    }

    // ------------------------------------------------------------------
    // Engine-only mint / burn
    // ------------------------------------------------------------------

    function mint(address to, uint256 amount) external onlyEngine {
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        totalSupply += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    /// @notice Burn `amount` from `from`. The holder must have approved the
    ///         engine first (same allowance rule as transferFrom), so the
    ///         engine can never burn tokens without the holder's consent.
    function burn(address from, uint256 amount) external onlyEngine {
        if (from == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (balanceOf[from] < amount) revert InsufficientBalance();

        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < amount) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - amount;
        }

        balanceOf[from] -= amount;
        totalSupply -= amount;
        emit Transfer(from, address(0), amount);
    }

    // ------------------------------------------------------------------
    // Standard ERC20
    // ------------------------------------------------------------------

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        if (spender == address(0)) revert ZeroAddress();
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < amount) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - amount;
        }
        _transfer(from, to, amount);
        return true;
    }

    function _transfer(address from, address to, uint256 amount) internal {
        if (to == address(0)) revert ZeroAddress();
        if (balanceOf[from] < amount) revert InsufficientBalance();
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }
}
