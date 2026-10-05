// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {Multicall} from "@openzeppelin/contracts/utils/Multicall.sol";
import {ITokenizedStrategy} from "@tokenized-strategy/interfaces/ITokenizedStrategy.sol";
import {IVault} from "@yearn-vaults/interfaces/IVault.sol";

import {IDebtAllocator} from "../interfaces/IDebtAllocator.sol";

/// @title TKSRelayerNG
/// @notice Keeps our strategies, vaults and debt allocators. Send a sweep's actions in one atomic `multicall`
/// @dev Must be the strategies' keeper, the vaults' REPORTING_MANAGER and a keeper on the debt allocators
contract TKSRelayerNG is Multicall {

    // ===============================================================
    // Storage
    // ===============================================================

    /// @notice Sets the keepers and can hand over ownership
    address public owner;

    /// @notice Addresses allowed to call the keeper functions
    mapping(address => bool) public keepers;

    // ===============================================================
    // Constructor
    // ===============================================================

    constructor() {
        owner = msg.sender;
    }

    // ===============================================================
    // Modifiers
    // ===============================================================

    modifier onlyKeepers() {
        require(keepers[msg.sender] || msg.sender == owner, "!keeper");
        _;
    }

    // ===============================================================
    // Keeper functions
    // ===============================================================

    /// @notice Tend a strategy
    /// @param _strategy The strategy
    function tendStrategy(
        address _strategy
    ) external onlyKeepers {
        ITokenizedStrategy(_strategy).tend();
    }

    /// @notice Report a strategy
    /// @param _strategy The strategy
    function harvestStrategy(
        address _strategy
    ) external onlyKeepers {
        ITokenizedStrategy(_strategy).report();
    }

    /// @notice Process a strategy's report on a vault
    /// @param _vault The vault
    /// @param _strategy The strategy
    function processReport(
        address _vault,
        address _strategy
    ) external onlyKeepers {
        IVault(_vault).process_report(_strategy);
    }

    /// @notice Move a strategy's debt if its debt allocator says so
    /// @dev Sized by the allocator when called, so an increase can use the idle freed by decreases earlier in the
    ///      same `multicall`
    /// @param _allocator The vault's debt allocator
    /// @param _vault The vault
    /// @param _strategy The strategy
    function updateDebt(
        address _allocator,
        address _vault,
        address _strategy
    ) external onlyKeepers {
        (bool _shouldUpdate, bytes memory _data) = IDebtAllocator(_allocator).shouldUpdateDebt(_vault, _strategy);
        if (_shouldUpdate) {
            (bool _success,) = _allocator.call(_data);
            require(_success, "!update");
        }
    }

    /// @notice Make any call as this contract
    /// @param _target The contract to call
    /// @param _data The calldata
    function forwardCall(
        address _target,
        bytes calldata _data
    ) external onlyKeepers {
        (bool _success,) = _target.call(_data);
        require(_success, "!call");
    }

    // ===============================================================
    // Owner functions
    // ===============================================================

    /// @notice Allow or disallow an address to call the keeper functions
    /// @param _keeper The address
    /// @param _allowed Whether it can call them
    function setKeeper(
        address _keeper,
        bool _allowed
    ) external {
        require(msg.sender == owner, "!owner");
        keepers[_keeper] = _allowed;
    }

    /// @notice Hand over ownership
    /// @param _owner The new owner
    function setOwner(
        address _owner
    ) external {
        require(msg.sender == owner, "!owner");
        owner = _owner;
    }

}
