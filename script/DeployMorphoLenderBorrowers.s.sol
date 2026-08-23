// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {Id} from "lender-borrower/interfaces/morpho/IMorpho.sol";
import {IStrategyInterface} from "lender-borrower/interfaces/IStrategyInterface.sol";
import {MorphoBlueLenderBorrower} from "lender-borrower/MorphoBlueLenderBorrower.sol";

import "forge-std/Script.sol";

interface ICentralAprOracle {

    function setOracle(address _strategy, address _oracle) external;

}

interface IMetaExchange {

    struct RouteStep {
        address exchange;
        address tokenFrom;
        address tokenTo;
    }

    function getRoute(address from, address to) external view returns (RouteStep[] memory);

}

// ---- Usage ----
// forge script script/DeployMorphoLenderBorrowers.s.sol:DeployMorphoLenderBorrowers --verify -g 150 --slow --etherscan-api-key $KEY --rpc-url $RPC_URL --broadcast
//
// Deploys Morpho Blue lender borrowers from Schlagonia/lender-borrower (branch `settles`),
// borrowing USDC into yvUSD. NOTE: requires USDC <-> collateral routes on the MetaExchange
// for every collateral — OETH routes must be set (SMS/operator) before this can run.

contract DeployMorphoLenderBorrowers is Script {

    address public constant DEPLOYER = 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa; // gm.johnnyonline.eth
    address public constant SMS = 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7; // sms mainnet
    address public constant ACCOUNTANT = 0x5A74Cb32D36f2f517DB6f7b0A0591e09b22cDE69; // sms accountant
    address public constant YHAAS = 0x604e586F17cE106B64185A7a0d2c1Da5bAce711E; // yHaaS mainnet
    address public constant GOV = 0xFEB4acf3df3cDEA7399794D0869ef76A6EfAff52; // yChad

    address public constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address public constant WSTETH = 0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0;
    address public constant OETH = 0x856c4Efb76C1D1AE02e20CEB03A2A6a08b0b8dC3;
    address public constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;

    address public constant YVUSD = 0x696d02Db93291651ED510704c9b286841d506987; // yvUSD
    address public constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb; // Morpho Blue
    address public constant USDC_USD_ORACLE = 0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6; // Chainlink USDC/USD
    address public constant STRATEGY_APR_ORACLE = 0x8C1dB64512A62A2E9528f4B54d8FbC924b99251c;
    address public constant EXCHANGE = 0x3E7A91F87c1b6C9D8FA806235fd69Aa0D7577caA; // MetaExchange

    ICentralAprOracle public constant APR_ORACLE = ICentralAprOracle(0x1981AD9F44F2EA9aDd2dC4AD7D075c102C70aF92);

    function run() public {
        uint256 _pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        require(vm.addr(_pk) == DEPLOYER, "!deployer");

        vm.startBroadcast(_pk);

        // OETH is on hold until USDC <-> OETH routes are set on the MetaExchange (venue + meta level):
        // asset: OETH, name: "Morpho OETH/yvUSD Lender Borrower"
        // marketId: 0xb8fef900b383db2dbbf4458c7f46acf5b140f26d603a6d1829963f241b82510e (OETH/USDC 86%)
        address[2] memory _assets = [WSTETH, WETH];
        bytes32[2] memory _marketIds = [
            bytes32(0xb323495f7e4148be5643a4ea4a8221eef163e4bccfdedc2a6f4696baacbc86cc), // wstETH/USDC 86%
            bytes32(0x94b823e6bd8ea533b4e33fbc307faea0b307301bc48763acc4d4aa4def7636cd) // WETH/USDC 86%
        ];
        string[2] memory _names = [
            "Morpho wstETH/yvUSD Lender Borrower",
            "Morpho WETH/yvUSD Lender Borrower"
        ];

        for (uint256 i = 0; i < _assets.length; i++) {
            require(IMetaExchange(EXCHANGE).getRoute(_assets[i], USDC).length > 0, "!routeToBorrow");
            require(IMetaExchange(EXCHANGE).getRoute(USDC, _assets[i]).length > 0, "!routeFromBorrow");

            IStrategyInterface _strategy = IStrategyInterface(
                address(
                    new MorphoBlueLenderBorrower(
                        _assets[i],
                        _names[i],
                        USDC,
                        YVUSD,
                        GOV,
                        MORPHO,
                        Id.wrap(_marketIds[i]),
                        USDC_USD_ORACLE,
                        EXCHANGE
                    )
                )
            );

            _strategy.setPerformanceFeeRecipient(ACCOUNTANT);
            _strategy.setKeeper(YHAAS);
            _strategy.setPerformanceFee(0);
            _strategy.setProfitMaxUnlockTime(0);
            _strategy.setAllowed(DEPLOYER, true);
            _strategy.setPendingManagement(SMS);
            _strategy.setEmergencyAdmin(SMS);

            APR_ORACLE.setOracle(address(_strategy), STRATEGY_APR_ORACLE);

            require(_strategy.pendingManagement() == SMS, "!management");
            require(_strategy.GOV() == GOV, "!gov");
            require(_strategy.borrowToken() == USDC, "!borrowToken");
            require(_strategy.lenderVault() == YVUSD, "!lenderVault");
            require(_strategy.performanceFee() == 0, "!fee");
            require(_strategy.profitMaxUnlockTime() == 0, "!unlock");
            require(_strategy.allowed(DEPLOYER), "!allowed");

            console.log("Strategy [%s]: %s", _names[i], address(_strategy));
        }

        vm.stopBroadcast();
    }

}

// Strategy [Morpho wstETH/yvUSD Lender Borrower]: 0xc7B499ce6b3ae65e5CBC077ab3f3CEE155CcC0F8
// Strategy [Morpho WETH/yvUSD Lender Borrower]: 0x7079874f4659f8a093Daac6035b6c87383529B40