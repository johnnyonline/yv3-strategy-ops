// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {TKSRelayerMulticall} from "../src/periphery/TKSRelayerMulticall.sol";

import "forge-std/Script.sol";

// ---- Usage ----
// forge script script/DeployTKSRelayerMulticall.s.sol:DeployTKSRelayerMulticall --verify --slow --broadcast
//
// Env: DEPLOYER_PRIVATE_KEY, KEEPER (the bot's signer), and per chain <CHAIN>_RPC_URL and <CHAIN>_SMS
// for CHAIN in ETH, BASE, ARB, KATANA, OP.
//
// Deploys to the same address on every chain: the deployer must be a fresh key, so the deploy is its
// first tx (nonce 0) on each chain. Then adds the keeper and hands ownership to that chain's SMS.

contract DeployTKSRelayerMulticall is Script {

    function run() public {
        uint256 _pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address _deployer = vm.addr(_pk);
        address _keeper = vm.envAddress("KEEPER");
        address _expected = vm.computeCreateAddress(_deployer, 0);

        string[5] memory _chains = ["ETH", "BASE", "ARB", "KATANA", "OP"];
        for (uint256 i = 0; i < _chains.length; i++) {
            vm.createSelectFork(vm.envString(string.concat(_chains[i], "_RPC_URL")));
            require(vm.getNonce(_deployer) == 0, "!nonce");

            vm.startBroadcast(_pk);
            TKSRelayerMulticall _multicaller = new TKSRelayerMulticall();
            _multicaller.setKeeper(_keeper, true);
            _multicaller.setOwner(vm.envAddress(string.concat(_chains[i], "_SMS")));
            vm.stopBroadcast();

            require(address(_multicaller) == _expected, "!address");
            console2.log(_chains[i], address(_multicaller));
        }
    }

}
