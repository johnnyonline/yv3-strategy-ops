// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.18;

import "forge-std/Script.sol";

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

interface IWETH {

    function deposit() external payable;

}

// ---- Usage ----
// forge script script/Deposit.s.sol:Deposit --rpc-url $RPC_URL --broadcast

contract Deposit is Script {

    address public constant DEPLOYER = 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa; // gm.johnnyonline.eth

    address public constant WSTETH = 0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0;
    address public constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;

    uint256 public constant AMOUNT = 0.04 ether;

    address public constant WSTETH_VAULT = 0xc7B499ce6b3ae65e5CBC077ab3f3CEE155CcC0F8; // Morpho wstETH/yvUSD
    address public constant WETH_VAULT = 0x7079874f4659f8a093Daac6035b6c87383529B40; // Morpho WETH/yvUSD

    function run() public {
        uint256 _pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        require(vm.addr(_pk) == DEPLOYER, "!deployer");

        vm.startBroadcast(_pk);

        // Wrap ETH if we don't have enough WETH
        uint256 _wethBal = ERC20(WETH).balanceOf(DEPLOYER);
        if (_wethBal < AMOUNT) IWETH(WETH).deposit{value: AMOUNT - _wethBal}();

        // Deposit into both vaults
        ERC20(WSTETH).approve(WSTETH_VAULT, AMOUNT);
        IERC4626(WSTETH_VAULT).deposit(AMOUNT, DEPLOYER);
        console.log("Deposited %s wstETH into vault %s", AMOUNT, WSTETH_VAULT);

        ERC20(WETH).approve(WETH_VAULT, AMOUNT);
        IERC4626(WETH_VAULT).deposit(AMOUNT, DEPLOYER);
        console.log("Deposited %s WETH into vault %s", AMOUNT, WETH_VAULT);

        vm.stopBroadcast();

        // Print balances
        console.log("--- Balances ---");
        console.log("Vault %s shares: %s", WSTETH_VAULT, ERC20(WSTETH_VAULT).balanceOf(DEPLOYER));
        console.log("Vault %s shares: %s", WETH_VAULT, ERC20(WETH_VAULT).balanceOf(DEPLOYER));
    }

}
