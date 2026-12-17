// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import "forge-std/Script.sol";

interface ILooper {

    function getCurrentLeverageRatio() external view returns (uint256);
    function targetLeverageRatio() external view returns (uint256);

}

interface IMulticaller {

    function forwardCall(address _target, bytes calldata _data) external;

}

// ---- Usage ----
// forge script script/TendSparkLooper.s.sol:TendSparkLooper --rpc-url https://rpc.flashbots.net/fast --interactive --with-gas-price 3gwei --priority-gas-price 1gwei --broadcast
//
// Tends the wstETH/WETH Spark Looper once. Its own tendTrigger never fires below its leverage band, so run this again
// until the leverage reaches the target. Only the keeper bot's key can send it, through the multicaller: --interactive
// asks for that key. Flashbots Protect keeps the swap out of the public mempool and never lands a tend that reverts.
// 
// cast send 0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567 "forwardCall(address,bytes)" 0x604e586F17cE106B64185A7a0d2c1Da5bAce711E 0x28071d9600000000000000000000000068a14629cb07c74259f481382fe8b6cfd8970121 --rpc-url https://rpc.flashbots.net/fast --interactive --gas-limit 1600000 --gas-price 3gwei --priority-gas-price 1gwei --nonce $(cast nonce 0x3a3a4d8fAEE61FdefEeab64Dc63e79b4E257A7Ca)
//
contract TendSparkLooper is Script {

    ILooper public constant LOOPER = ILooper(0x68A14629cb07c74259f481382fE8b6cFD8970121);
    address public constant RELAYER = 0x604e586F17cE106B64185A7a0d2c1Da5bAce711E; // The looper's keeper
    IMulticaller public constant MULTICALLER = IMulticaller(0x4E440bbC8D0a63fb53791fCb0375DF8E58f41567);

    function run() public {
        console2.log("Leverage before:", LOOPER.getCurrentLeverageRatio());

        vm.startBroadcast();
        MULTICALLER.forwardCall(RELAYER, abi.encodeWithSignature("tendStrategy(address)", address(LOOPER)));
        vm.stopBroadcast();

        console2.log("Leverage after: ", LOOPER.getCurrentLeverageRatio());
        console2.log("Target:         ", LOOPER.targetLeverageRatio());
    }

}
