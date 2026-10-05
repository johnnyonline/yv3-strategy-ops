// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {Multicall} from "@openzeppelin/contracts/utils/Multicall.sol";

import {IDebtAllocator} from "../interfaces/IDebtAllocator.sol";
import {ITKSRelayer} from "../interfaces/ITKSRelayer.sol";

/// @title TKS Relayer Multicall
/// @notice Lets our keepers send all of a sweep's keeper actions in one atomic `multicall`
/// @dev Must be added as a keeper on the TKS relayers it calls
contract TKSRelayerMulticall is Multicall {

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

    /// @param _owner The owner
    constructor(
        address _owner
    ) {
        owner = _owner;
    }

    // ===============================================================
    // Modifiers
    // ===============================================================

    modifier onlyKeepers() {
        require(keepers[msg.sender] || msg.sender == owner, "!keeper");
        _;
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

    // ===============================================================
    // Keeper functions
    // ===============================================================

    /// @notice Make any call as this contract, e.g. a tend, report or process report through a relayer
    /// @param _target The contract to call
    /// @param _data The calldata
    function forwardCall(
        address _target,
        bytes calldata _data
    ) external onlyKeepers {
        Address.functionCall(_target, _data);
    }

    /// @notice Move a strategy's debt if its debt allocator says so
    /// @dev Sized by the allocator when called, so an increase can use the idle freed by decreases earlier in the
    ///      same `multicall`
    /// @param _relayer The relayer that is a keeper on the allocator
    /// @param _allocator The vault's debt allocator
    /// @param _vault The vault
    /// @param _strategy The strategy
    function updateDebt(
        address _relayer,
        address _allocator,
        address _vault,
        address _strategy
    ) external onlyKeepers {
        (bool _shouldUpdate, bytes memory _data) = IDebtAllocator(_allocator).shouldUpdateDebt(_vault, _strategy);
        // On mainnet, the relayer returns false instead of reverting when the update fails
        if (_shouldUpdate) require(ITKSRelayer(_relayer).forwardCall(_allocator, _data), "!update");
    }

}
