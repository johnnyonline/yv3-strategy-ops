// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {IVault} from "@yearn-vaults/interfaces/IVault.sol";

import {IStrategyInterface as ILender} from "morpho-v2-lender/interfaces/IStrategyInterface.sol";
import {IOFTRemoteStrategy, IOFTStrategy} from "tokenized-cctp/interfaces/IOFTStrategy.sol";
import {OFTOptions} from "tokenized-cctp/libraries/OFTOptions.sol";

import {DeployYvAUSD} from "../../script/DeployYvAUSD.s.sol";

import "forge-std/Test.sol";

interface IERC20Like {

    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
    function approve(address, uint256) external returns (bool);

}

struct Origin {
    uint32 srcEid;
    bytes32 sender;
    uint64 nonce;
}

interface ILzReceiver {

    function lzReceive(
        Origin calldata _origin,
        bytes32 _guid,
        bytes calldata _message,
        address _executor,
        bytes calldata _extraData
    ) external payable;

}

interface ILzEndpoint {

    function lzCompose(
        address _from,
        address _to,
        bytes32 _guid,
        uint16 _index,
        bytes calldata _message,
        bytes calldata _extraData
    ) external payable;

}

/// @notice Rehearses the script's funding steps on the live deployment, then moves funds both ways
/// @dev A mainnet and a monad fork pinned after the deployment; the deployer is impersonated with its real balances.
///      LayerZero delivery replays the real packet: the adapter mints in `lzReceive`, the endpoint delivers the compose
///      Run with `forge test --network ethereum --match-path src/test/YvAUSD.t.sol`: forge refuses to mix a monad fork
///      into a run unless the network family is set
contract YvAUSDTest is DeployYvAUSD, Test {

    bytes32 internal constant PACKET_SENT = keccak256("PacketSent(bytes,bytes,address)");
    bytes32 internal constant COMPOSE_SENT = keccak256("ComposeSent(address,address,bytes32,uint16,bytes)");

    // 2026-11-29, before `seed()`. The monad block is ~2 minutes after the mainnet one
    uint256 internal constant ETH_BLOCK = 26_521_403;
    uint256 internal constant MONAD_BLOCK = 126_453_672;

    uint256 public ethFork;
    uint256 public monadFork;

    address public deployer = DEPLOYER;

    IVault public vault = VAULT;
    ILender public lender = ILender(LENDER);
    IOFTStrategy public origin = IOFTStrategy(ORIGIN);

    IVault public monadVault = VAULT;
    ILender public monadLender = ILender(MONAD_LENDER);
    IOFTRemoteStrategy public remote = IOFTRemoteStrategy(REMOTE);

    function setUp() public {
        ethFork = vm.createFork(vm.envString("ETH_RPC_URL"), ETH_BLOCK);
        monadFork = vm.createFork(vm.envString("MONAD_RPC_URL"), MONAD_BLOCK);
    }

    function test_setup() public {
        vm.selectFork(ethFork);
        assertEq(vault.apiVersion(), "3.0.4");
        assertEq(lender.apiVersion(), "3.0.4");
        assertEq(origin.apiVersion(), "3.0.4");
        assertEq(vault.role_manager(), deployer);
        assertEq(vault.deposit_limit(), DEPOSIT_LIMIT);
        assertFalse(vault.auto_allocate());
        assertEq(vault.get_default_queue()[0], address(lender));
        assertEq(vault.get_default_queue()[1], address(origin));
        assertEq(vault.strategies(address(origin)).max_debt, ORIGIN_MAX_DEBT);
        assertEq(origin.management(), deployer);
        assertEq(origin.keeper(), deployer);
        assertEq(origin.performanceFee(), 0);
        assertEq(origin.profitMaxUnlockTime(), 0);
        assertEq(origin.REMOTE_COUNTERPART(), address(remote));
        assertEq(origin.lzOptions().length, 0);
        assertTrue(origin.allowed(address(vault)));
        assertTrue(lender.allowed(address(vault)));
        assertEq(lender.management(), deployer);

        vm.selectFork(monadFork);
        assertEq(monadVault.apiVersion(), "3.0.4");
        assertEq(monadLender.apiVersion(), "3.0.4");
        assertEq(monadVault.get_default_queue()[0], address(monadLender));
        assertTrue(monadVault.auto_allocate());
        assertEq(remote.governance(), deployer);
        assertEq(remote.REMOTE_COUNTERPART(), address(origin));
        assertEq(remote.vault(), address(monadVault));
        assertEq(remote.OFT(), AUSD_OFT);
        assertEq(remote.lzOptions(), OFTOptions.composeOptions(LZ_RECEIVE_GAS, LZ_COMPOSE_GAS));
    }

    function test_roundTrip() public {
        uint256 _toLender = SEED - SEED_TO_MONAD;
        uint256 _toMonad = SEED_TO_MONAD;

        // 5. seed(): fund the origin, deposit, allocate to both strategies and bridge
        vm.selectFork(ethFork);
        vm.recordLogs();
        vm.startPrank(deployer);
        _seed();
        vm.stopPrank();
        assertEq(vault.balanceOf(deployer), SEED, "!shares");
        assertEq(vault.totalIdle(), 0, "!idle");
        assertApproxEqAbs(lender.totalAssets(), _toLender, 1, "!lender");
        assertEq(origin.remoteAssets(), _toMonad, "!remoteAssets");
        assertEq(origin.totalAssets(), _toMonad, "!origin");
        assertLt(address(origin).balance, ORIGIN_ETH, "!fee");

        // Arrives on monad. 6. start(): fund the remote and report. The report deploys the AUSD (the vault auto
        // allocates to the lender) and sends 1 unit home
        _relay(ETH_ENDPOINT, monadFork, MONAD_ENDPOINT);
        assertEq(IERC20Like(AUSD).balanceOf(address(remote)), _toMonad, "!arrived");
        vm.recordLogs();
        vm.startPrank(deployer);
        _start();
        vm.stopPrank();
        assertEq(monadVault.totalIdle(), 0, "!monad idle");
        assertApproxEqAbs(monadLender.totalAssets(), _toMonad - 1, 1, "!monad lender");
        assertApproxEqAbs(remote.totalAssets(), _toMonad - 1, 1, "!remote");
        assertLt(address(remote).balance, REMOTE_MON, "!monad fee");

        _relay(MONAD_ENDPOINT, ethFork, ETH_ENDPOINT);
        assertEq(origin.balanceOfAsset(), 1, "!unit arrived");

        // Earn on monad. With nothing loose the report withdraws 1,000 units and sends 1 of them home
        vm.selectFork(monadFork);
        skip(3 days);
        vm.startPrank(deployer);
        monadLender.report();
        monadVault.process_report(address(monadLender));
        skip(1 days + 1);
        assertGt(remote.totalAssets(), _toMonad, "!yield");
        vm.recordLogs();
        remote.report();
        vm.stopPrank();
        uint256 _remoteTotal = remote.totalAssets();
        assertApproxEqAbs(IERC20Like(AUSD).balanceOf(address(remote)), 999, 2, "!loose");

        _relay(MONAD_ENDPOINT, ethFork, ETH_ENDPOINT);
        assertEq(origin.balanceOfAsset(), 2, "!units arrived");
        assertEq(origin.remoteAssets(), _remoteTotal, "!reported");
        vm.startPrank(deployer);
        (uint256 _profit, uint256 _loss) = origin.report();
        vault.process_report(address(origin));
        vm.stopPrank();
        assertEq(_profit, _remoteTotal + 2 - _toMonad, "!profit");
        assertEq(_loss, 0, "!loss");

        // Partial withdrawal: tokens and report on one message
        vm.selectFork(monadFork);
        skip(1);
        vm.recordLogs();
        vm.prank(deployer);
        remote.processWithdrawal(10e6);
        uint256 _remoteLeft = remote.totalAssets();
        assertApproxEqAbs(_remoteLeft, _remoteTotal - 10e6, 2, "!remote left");

        _relay(MONAD_ENDPOINT, ethFork, ETH_ENDPOINT);
        uint256 _idle = origin.balanceOfAsset();
        assertApproxEqAbs(_idle, 10e6 + 2, 2, "!withdrawn");
        assertEq(origin.remoteAssets(), _remoteLeft, "!remoteAssets after withdrawal");
        uint256 _debt = vault.strategies(address(origin)).current_debt;
        vm.prank(deployer);
        vault.update_debt(address(origin), _debt - _idle);
        assertApproxEqAbs(vault.totalIdle(), _idle, 1, "!pulled"); // Share rounding

        // Full exit. REMOTE_MON paid three messages home, so the remote needs more for the fourth
        vm.selectFork(monadFork);
        skip(1);
        vm.recordLogs();
        vm.startPrank(deployer);
        payable(address(remote)).transfer(REMOTE_MON);
        remote.processWithdrawal(type(uint256).max);
        vm.stopPrank();
        _remoteLeft = remote.totalAssets();
        assertLe(_remoteLeft, 1, "!remote empty");
        assertEq(IERC20Like(AUSD).balanceOf(address(remote)), 0, "!remote loose");

        _relay(MONAD_ENDPOINT, ethFork, ETH_ENDPOINT);
        assertEq(origin.remoteAssets(), _remoteLeft, "!final report");
        vm.startPrank(deployer);
        origin.report();
        vault.process_report(address(origin));
        vault.update_debt(address(origin), 0);
        vault.update_debt(address(lender), 0);
        vm.stopPrank();
        assertLe(vault.totalDebt(), 1, "!debt");
        assertGe(vault.totalIdle(), _toLender + _toMonad, "!all back");
        assertLe(IERC20Like(AUSD).balanceOf(address(origin)), 1, "!origin empty");
    }

    /// @dev Delivers the last packet recorded on the source fork to the destination fork, with its compose if any
    function _relay(address _srcEndpoint, uint256 _dstFork, address _dstEndpoint) internal {
        Vm.Log[] memory _logs = vm.getRecordedLogs();
        bytes memory _packet;
        for (uint256 i = 0; i < _logs.length; i++) {
            if (_logs[i].emitter == _srcEndpoint && _logs[i].topics[0] == PACKET_SENT) {
                (_packet,,) = abi.decode(_logs[i].data, (bytes, bytes, address));
            }
        }
        require(_packet.length != 0, "!packet");
        (Origin memory _origin, bytes32 _guid, bytes memory _message) = this.parsePacket(_packet);

        vm.selectFork(_dstFork);
        vm.recordLogs();
        uint256 _gas = gasleft();
        vm.prank(_dstEndpoint);
        ILzReceiver(AUSD_OFT).lzReceive(_origin, _guid, _message, address(0), "");
        console2.log("lzReceive gas on chain", block.chainid, _gas - gasleft());

        _logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < _logs.length; i++) {
            if (_logs[i].emitter == _dstEndpoint && _logs[i].topics[0] == COMPOSE_SENT) {
                (address _from, address _to, bytes32 _composeGuid, uint16 _index, bytes memory _compose) =
                    abi.decode(_logs[i].data, (address, address, bytes32, uint16, bytes));
                _gas = gasleft();
                ILzEndpoint(_dstEndpoint).lzCompose(_from, _to, _composeGuid, _index, _compose, "");
                console2.log("lzCompose gas on chain", block.chainid, _gas - gasleft());
            }
        }
    }

    /// @dev PacketV1Codec: version(1) nonce(8) srcEid(4) sender(32) dstEid(4) receiver(32) guid(32) message
    function parsePacket(bytes calldata _packet) external pure returns (Origin memory, bytes32, bytes memory) {
        return (
            Origin({
                srcEid: uint32(bytes4(_packet[9:13])),
                sender: bytes32(_packet[13:45]),
                nonce: uint64(bytes8(_packet[1:9]))
            }),
            bytes32(_packet[81:113]),
            _packet[113:]
        );
    }

}
