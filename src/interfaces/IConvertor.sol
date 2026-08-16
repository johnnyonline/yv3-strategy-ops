// SPDX-License-Identifier: AGPL-3.0
pragma solidity ^0.8.18;

import {IStrategy} from "@tokenized-strategy/interfaces/IStrategy.sol";

/// @notice BaseConvertor tokenized strategy. Swaps `asset` into `want` via dutch auctions,
///         priced by `oracle`. Deployed via the ConvertorFactory.
interface IConvertor is IStrategy {
    // Immutables / views
    function GOV() external view returns (address);
    function WANT() external view returns (address);
    function SELL_ASSET_AUCTION() external view returns (address);
    function BUY_ASSET_AUCTION() external view returns (address);
    function MERKL_DISTRIBUTOR() external view returns (address);
    function oracle() external view returns (address);
    function open() external view returns (bool);
    function allowed(address _depositor) external view returns (bool);
    function startingPriceBps() external view returns (uint16);
    function maxSlippageBps() external view returns (uint16);
    function reportBuffer() external view returns (uint16);
    function decayRate() external view returns (uint256);
    function maxGasPriceToTend() external view returns (uint256);
    function minAmountToSell(address _token) external view returns (uint256);
    function maxAmountToSwap(address _token) external view returns (uint256);
    function balanceOfAsset() external view returns (uint256);
    function balanceOfWant() external view returns (uint256);
    function balanceOfAssetInAuction() external view returns (uint256);
    function balanceOfWantInAuction() external view returns (uint256);
    function totalWant() external view returns (uint256);
    function estimatedTotalAssets() external view returns (uint256);
    function kickable(address _from) external view returns (uint256);
    function auctionTrigger(address _from) external view returns (bool, bytes memory);

    // Keeper
    function kickAuction(address _from) external returns (uint256);

    // Management
    function setOpen(bool _open) external;
    function setAllowed(address _depositor, bool _allowed) external;
    function setStartingPriceBps(uint16 _startingPriceBps) external;
    function setMaxSlippageBps(uint16 _maxSlippageBps) external;
    function setReportBuffer(uint16 _reportBuffer) external;
    function setDecayRate(uint256 _decayRate) external;
    function setMaxGasPriceToTend(uint256 _maxGasPriceToTend) external;
    function setMinAmountToSell(address _token, uint256 _minAmountToSell) external;
    function setMaxAmountToSwap(address _token, uint256 _maxAmountToSwap) external;
    function setAuctionStepDuration(address _from, uint256 _stepDuration) external;
    function enableAuctionToken(address _token) external;
    function sweepAuctionToken(address _from, address _token) external;
    function claim(
        address[] calldata _users,
        address[] calldata _tokens,
        uint256[] calldata _amounts,
        bytes32[][] calldata _proofs
    ) external;

    // Governance (GOV only)
    function setOracle(address _oracle) external;
}
