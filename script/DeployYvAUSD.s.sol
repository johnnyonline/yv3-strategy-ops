// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IVault} from "@yearn-vaults/interfaces/IVault.sol";
import {IVaultFactory} from "@yearn-vaults/interfaces/IVaultFactory.sol";

import {MorphoVaultV2Limits} from "morpho-v2-lender/MorphoVaultV2Limits.sol";
import {MorphoVaultV2Lender} from "morpho-v2-lender/Strategy.sol";
import {IStrategyInterface as ILender} from "morpho-v2-lender/interfaces/IStrategyInterface.sol";
import {IOFTRemoteStrategy, IOFTStrategy} from "tokenized-cctp/interfaces/IOFTStrategy.sol";
import {OFTOptions} from "tokenized-cctp/libraries/OFTOptions.sol";
import {OFTRemoteStrategy} from "tokenized-cctp/oft/OFTRemoteStrategy.sol";
import {OFTStrategy} from "tokenized-cctp/oft/OFTStrategy.sol";

import "forge-std/Script.sol";

// ---- Usage ----
// Six single-chain runs, in this order. No --rpc-url: each run forks from ETH_RPC_URL / MONAD_RPC_URL.
// --network is required: forge refuses to mix a monad fork into a run unless the network family is set.
//
// 1. forge script script/DeployYvAUSD.s.sol:DeployYvAUSD --sig "monad()" --network monad --slow --broadcast
// 2. forge script script/DeployYvAUSD.s.sol:DeployYvAUSD --sig "mainnet()" --network ethereum --slow --broadcast
// 3. forge script script/DeployYvAUSD.s.sol:DeployYvAUSD --sig "remote(address,address)" $ORIGIN $MONAD_VAULT --network monad --broadcast
// 4. forge script script/DeployYvAUSD.s.sol:DeployYvAUSD --sig "enable(address,address,address)" $VAULT $ORIGIN $REMOTE --network ethereum --broadcast
// 5. forge script script/DeployYvAUSD.s.sol:DeployYvAUSD --sig "seed()" --network ethereum --slow --broadcast
// 6. forge script script/DeployYvAUSD.s.sol:DeployYvAUSD --sig "start()" --network monad --slow --broadcast
//
// Test in prod yvAUSD: a mainnet vault with a Morpho V2 lender and an OFT bridge strategy, whose remote on Monad
// deposits into a second yvAUSD with its own Morpho V2 lender. The deployer runs everything on both chains.
// Between 1 and 3 the deployer must send nothing else on Monad: `mainnet()` predicts the remote from its Monad nonce.
// 5 sends ETH to the origin, deposits, allocates and bridges. 6 sends MON to the remote and reports: run it once the
// AUSD has reached the remote, about 4 minutes after 5. The ETH and MON pay the LayerZero fees.
// To bridge more later: `update_debt` on the vault, then `tend()` on the origin.
// Verify with verify/yvausd/: forge's --verify sends the wrong sources for contracts under lib/.

contract DeployYvAUSD is Script {

    address public constant DEPLOYER = 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa; // gm.johnnyonline.eth

    // Same address on mainnet and monad
    address public constant AUSD = 0x00000000eFE302BEAA2b3e6e1b18d08D69a9012a;
    address public constant AUSD_OFT = 0x9CaB7Ede13dc56652E44D2404E969C212f22689b; // Agora mint/burn OFT adapter
    IVaultFactory public constant VAULT_FACTORY = IVaultFactory(0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F); // 3.0.4

    // Mainnet
    uint32 public constant ETH_EID = 30_101;
    address public constant ETH_ENDPOINT = 0x1a44076050125825900e736c501f859c50fE728c;
    address public constant GROVE_STEAKHOUSE_AUSD = 0xBEEfF0d672ab7F5018dFB614c93981045D4aA98a; // Morpho V2 vault
    address public constant UNI_V3_ROUTER = 0xE592427A0AEce92De3Edee1F18E0157C05861564;

    // Monad
    uint32 public constant MONAD_EID = 30_390;
    uint256 public constant MONAD_CHAIN_ID = 143;
    address public constant MONAD_ENDPOINT = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;
    address public constant ROCKAWAYX_INFINIFI_AUSD = 0xBD6d56b5b1b535B92D4A0A8C0a9e6Cfd9b545167; // Morpho V2 vault

    uint256 public constant DEPOSIT_LIMIT = 100_000_000e6;
    uint256 public constant ORIGIN_MAX_DEBT = 10_000_000e6;

    // Executor gas on mainnet for a remote send: token delivery, then the report. The adapter enforces none for these
    uint128 public constant LZ_RECEIVE_GAS = 250_000;
    uint128 public constant LZ_COMPOSE_GAS = 150_000;

    // Deployed 2026-11-29
    IVault public constant VAULT = IVault(0xd3d25B2DE298fd9c61F250223aEf467c234c56f9); // Both chains
    address public constant LENDER = 0xe83D21ddcA5FE9fF9e2DB2B53E9243E7655135B8;
    address public constant ORIGIN = 0x7FAE93860EdfdfD2E4c5eA216B93Be5430BdD192;
    address public constant MONAD_LENDER = 0x41Aadc8015095F025A487a8247d8e6F734E8B9D5;
    address public constant REMOTE = 0x6eD0Ff2766EfF1fb1E05Ce537F812F174c2b5AbD;

    uint256 public constant SEED = 100e6;
    uint256 public constant SEED_TO_MONAD = 50e6; // The rest goes to the lender
    uint256 public constant ORIGIN_ETH = 0.01 ether; // About 11 tends
    uint256 public constant REMOTE_MON = 1_000 ether; // 3 messages home

    function monad() public {
        uint256 _pk = _key();
        vm.createSelectFork(vm.envString("MONAD_RPC_URL"));

        vm.startBroadcast(_pk);
        (IVault _vault, address _lender) = _deployVaultAndLender(
            DEPLOYER, "Morpho RockawayX infiniFi AUSD Lender", ROCKAWAYX_INFINIFI_AUSD, address(0)
        );
        _vault.set_auto_allocate(true); // The remote's deposits go straight to the lender
        vm.stopBroadcast();

        console2.log("Monad vault:", address(_vault));
        console2.log("Monad lender:", _lender);
    }

    function mainnet() public {
        uint256 _pk = _key();

        // The remote is the deployer's next contract on Monad
        vm.createSelectFork(vm.envString("MONAD_RPC_URL"));
        address _remote = vm.computeCreateAddress(DEPLOYER, vm.getNonce(DEPLOYER));

        vm.createSelectFork(vm.envString("ETH_RPC_URL"));

        vm.startBroadcast(_pk);
        (IVault _vault, address _lender) = _deployVaultAndLender(
            DEPLOYER, "Morpho Grove x Steakhouse AUSD Lender", GROVE_STEAKHOUSE_AUSD, UNI_V3_ROUTER
        );
        address _origin = _deployOrigin(_vault, _remote);
        vm.stopBroadcast();

        console2.log("Vault:", address(_vault));
        console2.log("Lender:", _lender);
        console2.log("Origin:", _origin);
        console2.log("Predicted remote:", _remote);
    }

    function remote(address _origin, address _vault) public {
        uint256 _pk = _key();

        vm.createSelectFork(vm.envString("ETH_RPC_URL"));
        address _predicted = IOFTStrategy(_origin).REMOTE_COUNTERPART();

        vm.createSelectFork(vm.envString("MONAD_RPC_URL"));

        vm.startBroadcast(_pk);
        address _remote = _deployRemote(DEPLOYER, _origin, _vault);
        vm.stopBroadcast();

        require(_remote == _predicted, "!remote");
        console2.log("Remote:", _remote);
    }

    function enable(address _vault, address _origin, address _remote) public {
        uint256 _pk = _key();

        // The origin must not take debt before its counterpart exists and points back at it
        vm.createSelectFork(vm.envString("MONAD_RPC_URL"));
        require(IOFTRemoteStrategy(_remote).REMOTE_COUNTERPART() == _origin, "!counterpart");
        require(IOFTRemoteStrategy(_remote).OFT() == AUSD_OFT, "!oft");
        require(IOFTRemoteStrategy(_remote).ENDPOINT() == MONAD_ENDPOINT, "!endpoint");
        require(IOFTRemoteStrategy(_remote).REMOTE_EID() == ETH_EID, "!eid");
        require(IOFTRemoteStrategy(_remote).vault() == _vault, "!vault"); // Same address on both chains

        vm.createSelectFork(vm.envString("ETH_RPC_URL"));
        require(IOFTStrategy(_origin).REMOTE_COUNTERPART() == _remote, "!remote");

        vm.startBroadcast(_pk);
        IVault(_vault).update_max_debt_for_strategy(_origin, ORIGIN_MAX_DEBT);
        vm.stopBroadcast();
    }

    function seed() public {
        uint256 _pk = _key();
        vm.createSelectFork(vm.envString("ETH_RPC_URL"));

        vm.startBroadcast(_pk);
        _seed();
        vm.stopBroadcast();
    }

    function start() public {
        uint256 _pk = _key();
        vm.createSelectFork(vm.envString("MONAD_RPC_URL"));

        vm.startBroadcast(_pk);
        _start();
        vm.stopBroadcast();
    }

    function _seed() internal {
        payable(ORIGIN).transfer(ORIGIN_ETH);

        IERC20(AUSD).approve(address(VAULT), SEED);
        VAULT.deposit(SEED, DEPLOYER);
        VAULT.update_debt(LENDER, SEED - SEED_TO_MONAD);
        VAULT.update_debt(ORIGIN, SEED_TO_MONAD);
        IOFTStrategy(ORIGIN).tend();
    }

    function _start() internal {
        require(IERC20(AUSD).balanceOf(REMOTE) > 0, "!arrived");

        payable(REMOTE).transfer(REMOTE_MON);
        IOFTRemoteStrategy(REMOTE).report(); // Deploys the AUSD and sends the first report home
    }

    function _key() internal view returns (uint256 _pk) {
        _pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        require(vm.addr(_pk) == DEPLOYER, "!deployer");
    }

    function _deployVaultAndLender(
        address _deployer,
        string memory _lenderName,
        address _morphoVault,
        address _router
    ) internal returns (IVault _vault, address _lender) {
        _vault = IVault(VAULT_FACTORY.deploy_new_vault(AUSD, "AUSD yVault", "yvAUSD", _deployer, 1 days));
        _vault.set_role(_deployer, 16_383); // ALL
        _vault.set_deposit_limit(DEPOSIT_LIMIT);

        // Only the vault deposits, so it unlocks profit instead of the strategy
        _lender =
            address(new MorphoVaultV2Lender(AUSD, _lenderName, _morphoVault, _router, address(new MorphoVaultV2Limits())));
        ILender(_lender).setPerformanceFee(0);
        ILender(_lender).setProfitMaxUnlockTime(0);
        ILender(_lender).setAllowed(address(_vault), true);
        require(ILender(_lender).availableDepositLimit(address(_vault)) > 0, "!limit");

        _vault.add_strategy(_lender);
        _vault.update_max_debt_for_strategy(_lender, type(uint256).max);
    }

    function _deployOrigin(IVault _vault, address _remote) internal returns (address _origin) {
        // No options of its own: the adapter enforces the delivery gas for plain sends
        _origin = address(
            new OFTStrategy(
                AUSD, "AUSD Monad yvAUSD Bridge", AUSD_OFT, ETH_ENDPOINT, MONAD_EID, MONAD_CHAIN_ID, _remote, ""
            )
        );
        IOFTStrategy(_origin).setPerformanceFee(0);
        IOFTStrategy(_origin).setProfitMaxUnlockTime(0);
        IOFTStrategy(_origin).setAllowed(address(_vault), true);

        // Max debt stays 0 until `enable()`
        _vault.add_strategy(_origin);
    }

    function _deployRemote(address _deployer, address _origin, address _vault) internal returns (address) {
        return address(
            new OFTRemoteStrategy(
                AUSD,
                _deployer,
                AUSD_OFT,
                MONAD_ENDPOINT,
                ETH_EID,
                _origin,
                _vault,
                OFTOptions.composeOptions(LZ_RECEIVE_GAS, LZ_COMPOSE_GAS)
            )
        );
    }

}

// 1.
// Monad vault: 0xd3d25B2DE298fd9c61F250223aEf467c234c56f9
// Monad lender: 0x41Aadc8015095F025A487a8247d8e6F734E8B9D5

// 2.
// Vault: 0xd3d25B2DE298fd9c61F250223aEf467c234c56f9
// Lender: 0xe83D21ddcA5FE9fF9e2DB2B53E9243E7655135B8
// Origin: 0x7FAE93860EdfdfD2E4c5eA216B93Be5430BdD192
// Predicted remote: 0x6eD0Ff2766EfF1fb1E05Ce537F812F174c2b5AbD