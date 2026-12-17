// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {IConvertor4626} from "../src/interfaces/IConvertor4626.sol";
import {IConvertor4626Factory} from "../src/interfaces/IConvertor4626Factory.sol";

import "forge-std/Script.sol";

interface ICentralAprOracle {

    function oracles(address _strategy) external view returns (address);
    function setOracle(address _strategy, address _oracle) external;

}

interface ICommonReportTrigger {

    function customStrategyTrigger(address _strategy) external view returns (address);
    function setCustomStrategyTrigger(address _strategy, address _trigger) external;

}

interface IReportDelayTrigger {

    function getReportDelay(address _strategy) external view returns (uint256);
    function setMinReportDelay(address _strategy, uint256 _delay) external;

}

// ---- Usage ----
// Run from SMS. The factory sets pendingManagement straight to SMS, so deploying from SMS lets one
// batch deploy, accept management and configure atomically — replicate via strategist-ms.
// Fork test against anvil (--auto-impersonate):
// forge script script/DeployUsdtToYvUsdc1Convertor.s.sol:DeployUsdtToYvUsdc1Convertor --rpc-url http://localhost:8545 --sender 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7 --unlocked --broadcast

contract DeployUsdtToYvUsdc1Convertor is Script {

    string private constant NAME = "USDT to yvUSDC-1 Convertor";

    address private constant SMS = 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7; // sms mainnet
    address private constant YCHAD = 0xFEB4acf3df3cDEA7399794D0869ef76A6EfAff52; // gov, can setOracle

    address private constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7; // asset
    address private constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48; // want
    address private constant YVUSDC_1 = 0xBe53A109B494E5c9f97b9Cd39Fe969BE68BF6204; // want goes in here
    address private constant YVUSDT_1 = 0x310B7Ea7475A0B449Cfd73bE81522F1B88eFAFaa; // only allowed depositor
    address private constant ORACLE = 0x598245A00248dCfE567117cA6740038Fbf6bED43; // Morpho oracle with no feeds, fixed 1:1

    uint256 private constant MIN_USDT_TO_SELL = 10_000e6; // auctionTrigger fires above this
    uint256 private constant MIN_USDC_TO_DEPOSIT = 10_000e6; // tendTrigger deposits loose USDC above this
    uint16 private constant MAX_SLIPPAGE_BPS = 15; // auction floor 0.15% below 1:1

    IConvertor4626Factory private constant CONVERTOR_FACTORY =
        IConvertor4626Factory(0x086775EffdE344594a246285B4e1CF2c6d0524BF);
    ICentralAprOracle private constant APR_ORACLE = ICentralAprOracle(0x1981AD9F44F2EA9aDd2dC4AD7D075c102C70aF92);
    address private constant REMAPPING_ORACLE = 0xf98b83F3eFEbd031D673953C7125451686fAeF34; // vault() apr net of its fee
    ICommonReportTrigger private constant REPORT_TRIGGER =
        ICommonReportTrigger(0xf8dF17a35c88AbB25e83C92f9D293B4368b9D52D);
    IReportDelayTrigger private constant DELAY_REPORT_TRIGGER =
        IReportDelayTrigger(0x7D0Edcad30ceA4270d7AC62a4573E4B6FD969f5E); // per-strategy delay, SMS owned
    uint256 private constant REPORT_DELAY = 7 days; // keeper reports after yvUSDC-1 yield covers the conversion cost

    function run() external {
        vm.startBroadcast();

        IConvertor4626 _convertor =
            IConvertor4626(CONVERTOR_FACTORY.newConvertor4626(USDT, NAME, USDC, ORACLE, YVUSDC_1, YCHAD));

        _convertor.acceptManagement();
        _convertor.setPerformanceFee(0);
        _convertor.setProfitMaxUnlockTime(0);
        _convertor.setAllowed(YVUSDT_1, true);
        _convertor.setMinAmountToSell(USDT, MIN_USDT_TO_SELL);
        _convertor.setMinAmountToSell(USDC, MIN_USDC_TO_DEPOSIT);
        _convertor.setMaxSlippageBps(MAX_SLIPPAGE_BPS);

        APR_ORACLE.setOracle(address(_convertor), REMAPPING_ORACLE);
        DELAY_REPORT_TRIGGER.setMinReportDelay(address(_convertor), REPORT_DELAY);
        REPORT_TRIGGER.setCustomStrategyTrigger(address(_convertor), address(DELAY_REPORT_TRIGGER));

        require(CONVERTOR_FACTORY.deployments4626(USDT, USDC, YVUSDC_1) == address(_convertor), "!deployment");
        require(_convertor.management() == SMS, "!management");
        require(_convertor.GOV() == YCHAD, "!gov");
        require(_convertor.oracle() == ORACLE, "!oracle");
        require(_convertor.vault() == YVUSDC_1, "!vault");
        require(_convertor.performanceFee() == 0, "!fee");
        require(_convertor.profitMaxUnlockTime() == 0, "!unlock");
        require(_convertor.allowed(YVUSDT_1), "!allowed");
        require(_convertor.minAmountToSell(USDT) == MIN_USDT_TO_SELL, "!minAsset");
        require(_convertor.minAmountToSell(USDC) == MIN_USDC_TO_DEPOSIT, "!minWant");
        require(_convertor.maxSlippageBps() == MAX_SLIPPAGE_BPS, "!slippage");
        require(APR_ORACLE.oracles(address(_convertor)) == REMAPPING_ORACLE, "!aprOracle");
        require(DELAY_REPORT_TRIGGER.getReportDelay(address(_convertor)) == REPORT_DELAY, "!delay");
        require(REPORT_TRIGGER.customStrategyTrigger(address(_convertor)) == address(DELAY_REPORT_TRIGGER), "!trigger");

        vm.stopBroadcast();

        console.log("-----------------------------");
        console.log("USDT to yvUSDC-1 Convertor deployed at: ", address(_convertor));
        console.log("-----------------------------");
    }

}
