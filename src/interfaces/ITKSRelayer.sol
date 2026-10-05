// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

interface ITKSRelayer {

    function keepers(
        address _address
    ) external view returns (bool);

    function setKeeper(
        address _address,
        bool _allowed
    ) external;

    function tendStrategy(
        address _strategyAddress
    ) external;

    function harvestStrategy(
        address _strategyAddress
    ) external;

    function processReport(
        address _vaultAddress,
        address _strategyAddress
    ) external;

    /// @dev On mainnet, returns false instead of reverting when the forwarded call fails
    function forwardCall(
        address _target,
        bytes memory _data
    ) external returns (bool success);

}
