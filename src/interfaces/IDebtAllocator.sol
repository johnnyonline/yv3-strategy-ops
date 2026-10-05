// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

interface IDebtAllocator {

    /// @notice Whether the strategy's debt should move, and the `update_debt` calldata to do it
    /// @dev An increase is capped by the vault's idle at the time of the call
    function shouldUpdateDebt(
        address _vault,
        address _strategy
    ) external view returns (bool, bytes memory);

    function setKeeper(
        address _address,
        bool _allowed
    ) external;

    function setMinimumChange(
        address _vault,
        uint256 _minimumChange
    ) external;

    function setStrategyDebtRatio(
        address _vault,
        address _strategy,
        uint256 _targetRatio,
        uint256 _maxRatio
    ) external;

}
