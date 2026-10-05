// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {TKSRelayerMulticall} from "../src/periphery/TKSRelayerMulticall.sol";

import "forge-std/Script.sol";

// ---- Usage ----
// forge script script/DeployTKSRelayerMulticall.s.sol:DeployTKSRelayerMulticall --verify --etherscan-api-key $KEY --broadcast
//
// Deploys with CREATE2 to the same address on every chain, adds the keeper, and hands ownership to that chain's SMS.
// No --rpc-url: the script forks each chain from its <CHAIN>_RPC_URL.

contract DeployTKSRelayerMulticall is Script {

    address public constant DEPLOYER = 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa; // gm.johnnyonline.eth
    address public constant KEEPER = 0x420ACF637D662b80cca8bEfb327AA24039E7e0Fa; // gm.johnnyonline.eth

    function run() public {
        uint256 _pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        require(vm.addr(_pk) == DEPLOYER, "!deployer");

        string[5] memory _chains = ["ETH", "BASE", "ARB", "KATANA", "OP"];
        uint256[5] memory _chainIds = [uint256(1), 8453, 42_161, 747_474, 10];
        address[5] memory _sms = [
            0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7, // sms mainnet
            0x01fE3347316b2223961B20689C65eaeA71348e93, // sms base
            0x6346282DB8323A54E840c6C772B4399C9c655C0d, // sms arbitrum
            0xBe7c7efc1ef3245d37E3157F76A512108D6D7aE6, // sms katana
            0xea3a15df68fCdBE44Fdb0DB675B2b3A14a148b26 // sms optimism
        ];

        address _expected;
        for (uint256 i = 0; i < _chains.length; i++) {
            vm.createSelectFork(vm.envString(string.concat(_chains[i], "_RPC_URL")));
            require(block.chainid == _chainIds[i], "!chainId");

            vm.startBroadcast(_pk);
            TKSRelayerMulticall _multicaller = new TKSRelayerMulticall{salt: bytes32(0)}(DEPLOYER);
            _multicaller.setKeeper(KEEPER, true);
            _multicaller.setOwner(_sms[i]);
            vm.stopBroadcast();

            if (i == 0) _expected = address(_multicaller);
            require(address(_multicaller) == _expected, "!address");
            console2.log(_chains[i], address(_multicaller));
        }
    }

}

// == Logs ==
// ETH 0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567
// BASE 0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567
// ARB 0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567
// KATANA 0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567
// OP 0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567
