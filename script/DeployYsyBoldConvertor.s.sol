// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {IConvertor} from "../src/interfaces/IConvertor.sol";
import {IConvertorFactory} from "../src/interfaces/IConvertorFactory.sol";

import "forge-std/Script.sol";

// ---- Usage ----
// Run from SMS. The factory sets pendingManagement straight to SMS, so deploying from SMS lets one
// batch deploy, accept management and configure atomically — replicate via strategist-ms.
// Fork test against anvil (--auto-impersonate):
// forge script script/DeployYsyBoldConvertor.s.sol:DeployYsyBoldConvertor --rpc-url http://localhost:8545 --sender 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7 --unlocked --broadcast

contract DeployYsyBoldConvertor is Script {

    string private constant NAME = "USDC to ysyBOLD Convertor";

    address private constant DEPLOYER = 0x285E3b1E82f74A99D07D2aD25e159E75382bB43B; // deployer, whitelisted depositor
    address private constant SMS = 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7; // sms mainnet

    address private constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48; // asset
    address private constant YSYBOLD = 0x23346B04a7f55b8760E5860AA5A77383D63491cD; // want, st-yBOLD
    address private constant ORACLE = 0x405568114Ee8058d0ca1Bbe95DA1f929279BaE65; // ysyBOLD/USDC oracle
    address private constant DADDY = 0x4e8341C77c94cCE982AB96d92BB28D69f4638290; // gov, can setOracle. also the oracle's admin

    uint256 private constant MIN_USDC_TO_SELL = 100e6; // 100 USDC. auctions off below this
    uint256 private constant MIN_YSYBOLD_TO_SELL = 100 ether; // 100 ysyBOLD. buy-side, for withdrawals
    uint256 private constant MAX_USDC_TO_SWAP = 100_000e6; // cap per kick, 0 = unlimited
    uint256 private constant MAX_YSYBOLD_TO_SWAP = 100_000 ether; // cap per kick, 0 = unlimited

    uint16 private constant STARTING_PRICE_BPS = 10_050; // auction starts 0.5% above oracle price
    uint16 private constant MAX_SLIPPAGE_BPS = 5; // factory default. price floor 0.05% below oracle

    IConvertorFactory private constant CONVERTOR_FACTORY =
        IConvertorFactory(0x3446c5D7355C64BE3Ec6D6B9Fda7e0f7454a6bA3);

    function run() external {
        vm.startBroadcast();

        IConvertor _convertor = IConvertor(CONVERTOR_FACTORY.newConvertor(USDC, NAME, YSYBOLD, ORACLE, DADDY));

        _convertor.acceptManagement();
        _convertor.setPerformanceFee(0);
        _convertor.setProfitMaxUnlockTime(0);
        _convertor.setAllowed(DEPLOYER, true);
        _convertor.setMinAmountToSell(USDC, MIN_USDC_TO_SELL);
        _convertor.setMinAmountToSell(YSYBOLD, MIN_YSYBOLD_TO_SELL);
        _convertor.setMaxAmountToSwap(USDC, MAX_USDC_TO_SWAP);
        _convertor.setMaxAmountToSwap(YSYBOLD, MAX_YSYBOLD_TO_SWAP);
        _convertor.setStartingPriceBps(STARTING_PRICE_BPS);

        require(CONVERTOR_FACTORY.deployments(USDC, YSYBOLD) == address(_convertor), "!deployment");
        require(_convertor.management() == SMS, "!management");
        require(_convertor.GOV() == DADDY, "!gov");
        require(_convertor.oracle() == ORACLE, "!oracle");
        require(_convertor.performanceFee() == 0, "!fee");
        require(_convertor.profitMaxUnlockTime() == 0, "!unlock");
        require(_convertor.allowed(DEPLOYER), "!allowed");
        require(_convertor.minAmountToSell(USDC) == MIN_USDC_TO_SELL, "!minAsset");
        require(_convertor.minAmountToSell(YSYBOLD) == MIN_YSYBOLD_TO_SELL, "!minWant");
        require(_convertor.maxAmountToSwap(USDC) == MAX_USDC_TO_SWAP, "!maxAsset");
        require(_convertor.maxAmountToSwap(YSYBOLD) == MAX_YSYBOLD_TO_SWAP, "!maxWant");
        require(_convertor.startingPriceBps() == STARTING_PRICE_BPS, "!startingPrice");
        require(_convertor.maxSlippageBps() == MAX_SLIPPAGE_BPS, "!slippage");

        vm.stopBroadcast();

        console.log("-----------------------------");
        console.log("ysyBOLD Convertor deployed at: ", address(_convertor));
        console.log("-----------------------------");
    }

}
