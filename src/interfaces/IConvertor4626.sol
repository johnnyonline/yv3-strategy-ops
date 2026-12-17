// SPDX-License-Identifier: AGPL-3.0
pragma solidity ^0.8.18;

import {IConvertor} from "./IConvertor.sol";

/// @notice BaseConvertor4626 tokenized strategy. A convertor that deposits `want` into an ERC4626 `vault`.
///         Deployed via the Convertor4626Factory.
interface IConvertor4626 is IConvertor {
    // Immutables / views
    function vault() external view returns (address);
    function balanceOfVault() external view returns (uint256);
    function valueOfVault() external view returns (uint256);
    function vaultsMaxWithdraw() external view returns (uint256);

    // Keeper
    function deployLooseWant() external returns (uint256);
    function freeWant(uint256 _wantAmount) external;
    function freeWantFromVault(uint256 _wantAmount) external;
}
