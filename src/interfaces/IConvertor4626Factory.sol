// SPDX-License-Identifier: AGPL-3.0
pragma solidity ^0.8.18;

interface IConvertor4626Factory {
    function newConvertor4626(
        address _asset,
        string calldata _name,
        address _want,
        address _oracle,
        address _vault,
        address _gov
    ) external returns (address);

    function deployments4626(address _asset, address _want, address _vault) external view returns (address);
    function isDeployedConvertor4626(address _strategy) external view returns (bool);

    function management() external view returns (address);
    function performanceFeeRecipient() external view returns (address);
    function keeper() external view returns (address);
    function emergencyAdmin() external view returns (address);
}
