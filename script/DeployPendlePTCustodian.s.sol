// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {PendlePTCustodian} from "../src/periphery/PendlePTCustodian.sol";

import "forge-std/Script.sol";

// ---- Usage ----
// forge script script/DeployPendlePTCustodian.s.sol:DeployPendlePTCustodian --verify --etherscan-api-key $KEY --broadcast
//
// Deploys the custodian that holds the USD3 Pendle PT Maxi's SY-USD3 while the SMS swaps it into the Jul-2027 PT.
// No --rpc-url: the script forks mainnet from ETH_RPC_URL.

contract DeployPendlePTCustodian is Script {

    address public constant DEPLOYER = 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa; // gm.johnnyonline.eth

    function run() public {
        uint256 _pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        require(vm.addr(_pk) == DEPLOYER, "!deployer");

        vm.createSelectFork(vm.envString("ETH_RPC_URL"));
        require(block.chainid == 1, "!chainId");

        vm.startBroadcast(_pk);
        PendlePTCustodian _custodian = new PendlePTCustodian();
        vm.stopBroadcast();

        console2.log("custodian", address(_custodian));
    }

}
