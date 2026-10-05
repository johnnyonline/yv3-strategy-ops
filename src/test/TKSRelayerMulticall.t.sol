// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {Test} from "forge-std/Test.sol";

import {ITokenizedStrategy} from "@tokenized-strategy/interfaces/ITokenizedStrategy.sol";
import {IVault} from "@yearn-vaults/interfaces/IVault.sol";

import {IDebtAllocator} from "../interfaces/IDebtAllocator.sol";
import {ITKSRelayer} from "../interfaces/ITKSRelayer.sol";
import {TKSRelayerMulticall} from "../periphery/TKSRelayerMulticall.sol";

contract TKSRelayerMulticallTest is Test {

    TKSRelayerMulticall public multicaller;

    address public keeper = address(4);

    address public constant SMS = 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7; // owns the relayer and the allocator
    address public constant STRATEGY_A = 0xfb4F83c3923eab7B6254cD2399C206109970F95e; // USDC To SKY USDS Depositor
    address public constant STRATEGY_B = 0x7501EAE6b5C2Cb0A6EDAC908E3A679B20eDd737b; // Flex yvUSD/USDC Lender
    address public constant UNHEALTHY = 0x6dec370EfA894d48D8C55012B0Cd6f3C1C7C4616; // its report fails the health check
    address public constant OLD_RELAYER_STRATEGY = 0x6701DEa9809dEaf068B8445798d0E19B025480Fe; // USDS Compound V3 Lender
    address public constant PERMISSIONLESS_RELAYER = 0x52605BbF54845f520a3E94792d019f62407db2f8;
    address public constant PERMISSIONLESS_STRATEGY = 0x5f76526390d9cd9944d65C605C5006480FA1bFcB; // Sturdy Swell Aggregator Compounder

    ITKSRelayer public constant RELAYER = ITKSRelayer(0x604e586F17cE106B64185A7a0d2c1Da5bAce711E);
    ITKSRelayer public constant OLD_RELAYER = ITKSRelayer(0xc2d26d13582324f10c7c3753B8F5Fc71011EcF57);
    IVault public constant VAULT = IVault(0x863687e4E9751b57F38b4B0ebA04744C72d0f7B8); // yvFlexUSDC
    IDebtAllocator public constant ALLOCATOR = IDebtAllocator(0x1e9eB053228B1156831759401dE0E115356b8671); // yvFlexUSDC's

    function setUp() public {
        uint256 _blockNumber = 26_119_173; // Caching for faster tests
        vm.selectFork(vm.createFork(vm.envString("ETH_RPC_URL"), _blockNumber));

        // Deploy, set the keeper, then hand over to the SMS
        multicaller = new TKSRelayerMulticall(address(this));
        multicaller.setKeeper(keeper, true);
        multicaller.setOwner(SMS);

        vm.prank(SMS);
        RELAYER.setKeeper(address(multicaller), true);
    }

    function test_reportThenProcessReport() public {
        bytes[] memory _calls = new bytes[](2);
        _calls[0] = _report(STRATEGY_A);
        _calls[1] = _processReport(STRATEGY_A);

        vm.prank(keeper);
        multicaller.multicall(_calls);

        assertEq(ITokenizedStrategy(STRATEGY_A).lastReport(), block.timestamp);
        assertEq(VAULT.strategies(STRATEGY_A).last_report, block.timestamp);
    }

    function test_reportThroughBothRelayers() public {
        vm.prank(SMS);
        OLD_RELAYER.setKeeper(address(multicaller), true);

        bytes[] memory _calls = new bytes[](2);
        _calls[0] = _forward(address(OLD_RELAYER), abi.encodeCall(ITKSRelayer.harvestStrategy, (OLD_RELAYER_STRATEGY)));
        _calls[1] = _report(STRATEGY_A);

        vm.prank(keeper);
        multicaller.multicall(_calls);

        assertEq(ITokenizedStrategy(OLD_RELAYER_STRATEGY).lastReport(), block.timestamp);
        assertEq(ITokenizedStrategy(STRATEGY_A).lastReport(), block.timestamp);
    }

    function test_reportThroughThePermissionlessRelayer() public {
        bytes[] memory _calls = new bytes[](2);
        _calls[0] =
            _forward(PERMISSIONLESS_RELAYER, abi.encodeWithSignature("report(address)", PERMISSIONLESS_STRATEGY));
        _calls[1] = _report(STRATEGY_A);

        vm.prank(keeper);
        multicaller.multicall(_calls);

        assertEq(ITokenizedStrategy(PERMISSIONLESS_STRATEGY).lastReport(), block.timestamp);
        assertEq(ITokenizedStrategy(STRATEGY_A).lastReport(), block.timestamp);
    }

    function test_tend() public {
        bytes[] memory _calls = new bytes[](1);
        _calls[0] = _forward(address(RELAYER), abi.encodeCall(ITKSRelayer.tendStrategy, (STRATEGY_A)));

        vm.prank(keeper);
        multicaller.multicall(_calls);
    }

    function test_failedCallRevertsAllWithReason() public {
        uint256 _lastReport = ITokenizedStrategy(STRATEGY_A).lastReport();

        bytes[] memory _calls = new bytes[](2);
        _calls[0] = _report(STRATEGY_A);
        _calls[1] = _report(UNHEALTHY);

        // The strategy's own revert reason comes back
        vm.prank(keeper);
        vm.expectRevert("healthCheck");
        multicaller.multicall(_calls);

        // The first report was rolled back too
        assertEq(ITokenizedStrategy(STRATEGY_A).lastReport(), _lastReport);
    }

    function test_updateDebt_increaseUsesIdleFreedInTheSameTx() public {
        _setRatios();

        // The vault has no idle, so on its own the allocator won't grow B
        assertEq(VAULT.totalIdle(), 0);
        (bool _shouldDecrease,) = ALLOCATOR.shouldUpdateDebt(address(VAULT), STRATEGY_A);
        (bool _shouldIncrease, bytes memory _reason) = ALLOCATOR.shouldUpdateDebt(address(VAULT), STRATEGY_B);
        assertTrue(_shouldDecrease);
        assertFalse(_shouldIncrease);
        assertEq(string(_reason), "No Idle");

        uint256 _debtA = VAULT.strategies(STRATEGY_A).current_debt;
        uint256 _debtB = VAULT.strategies(STRATEGY_B).current_debt;

        bytes[] memory _calls = new bytes[](2);
        _calls[0] = _updateDebt(STRATEGY_A); // decrease first
        _calls[1] = _updateDebt(STRATEGY_B);

        vm.prank(keeper);
        multicaller.multicall(_calls);

        // In one tx, A went down and B took (almost) all of what A freed
        uint256 _freed = _debtA - VAULT.strategies(STRATEGY_A).current_debt;
        uint256 _added = VAULT.strategies(STRATEGY_B).current_debt - _debtB;
        assertGt(_freed, 0);
        assertApproxEqAbs(_added, _freed, _freed / 100);
    }

    function test_updateDebtAndReportsInOneTx() public {
        _setRatios();
        uint256 _debtA = VAULT.strategies(STRATEGY_A).current_debt;
        uint256 _debtB = VAULT.strategies(STRATEGY_B).current_debt;

        bytes[] memory _calls = new bytes[](4);
        _calls[0] = _updateDebt(STRATEGY_A);
        _calls[1] = _updateDebt(STRATEGY_B);
        _calls[2] = _report(STRATEGY_B);
        _calls[3] = _processReport(STRATEGY_B);

        vm.prank(keeper);
        multicaller.multicall(_calls);

        assertLt(VAULT.strategies(STRATEGY_A).current_debt, _debtA);
        assertGt(VAULT.strategies(STRATEGY_B).current_debt, _debtB);
        assertEq(ITokenizedStrategy(STRATEGY_B).lastReport(), block.timestamp);
        assertEq(VAULT.strategies(STRATEGY_B).last_report, block.timestamp);
    }

    function test_updateDebt_noUpdateIsANoOp() public {
        // Ratios untouched, so the allocator has nothing to move
        (bool _shouldUpdate,) = ALLOCATOR.shouldUpdateDebt(address(VAULT), STRATEGY_A);
        assertFalse(_shouldUpdate);
        uint256 _debtA = VAULT.strategies(STRATEGY_A).current_debt;

        bytes[] memory _calls = new bytes[](1);
        _calls[0] = _updateDebt(STRATEGY_A);

        vm.prank(keeper);
        multicaller.multicall(_calls);

        assertEq(VAULT.strategies(STRATEGY_A).current_debt, _debtA);
    }

    function test_updateDebt_revertsIfTheUpdateFails() public {
        _setRatios();

        // The allocator now rejects the relayer, so forwardCall returns false
        vm.prank(SMS);
        ALLOCATOR.setKeeper(address(RELAYER), false);

        bytes[] memory _calls = new bytes[](1);
        _calls[0] = _updateDebt(STRATEGY_A);

        vm.prank(keeper);
        vm.expectRevert("!update");
        multicaller.multicall(_calls);
    }

    function test_onlyKeepers() public {
        bytes[] memory _calls = new bytes[](2);
        _calls[0] = _updateDebt(STRATEGY_A);
        _calls[1] = _report(STRATEGY_A);

        for (uint256 i = 0; i < _calls.length; ++i) {
            // Directly
            vm.expectRevert("!keeper");
            (bool _success,) = address(multicaller).call(_calls[i]);
            assertTrue(_success); // expectRevert flips a matching revert into success

            // Through multicall
            bytes[] memory _one = new bytes[](1);
            _one[0] = _calls[i];
            vm.expectRevert("!keeper");
            multicaller.multicall(_one);
        }
    }

    function test_ownership() public {
        assertEq(multicaller.owner(), SMS);
        assertTrue(multicaller.keepers(keeper));

        vm.startPrank(keeper);
        vm.expectRevert("!owner");
        multicaller.setKeeper(keeper, false);
        vm.expectRevert("!owner");
        multicaller.setOwner(keeper);
        vm.stopPrank();
    }

    // A from ~19% to 10%, B from ~54% to 63%
    function _setRatios() internal {
        vm.startPrank(SMS);
        ALLOCATOR.setMinimumChange(address(VAULT), 1e6);
        ALLOCATOR.setStrategyDebtRatio(address(VAULT), STRATEGY_A, 1_000, 1_000);
        ALLOCATOR.setStrategyDebtRatio(address(VAULT), STRATEGY_B, 6_300, 6_300);
        vm.stopPrank();
        vm.fee(1 gwei);
    }

    function _forward(
        address _target,
        bytes memory _data
    ) internal pure returns (bytes memory) {
        return abi.encodeCall(TKSRelayerMulticall.forwardCall, (_target, _data));
    }

    function _updateDebt(
        address _strategy
    ) internal pure returns (bytes memory) {
        return abi.encodeCall(
            TKSRelayerMulticall.updateDebt, (address(RELAYER), address(ALLOCATOR), address(VAULT), _strategy)
        );
    }

    function _report(
        address _strategy
    ) internal pure returns (bytes memory) {
        return _forward(address(RELAYER), abi.encodeCall(ITKSRelayer.harvestStrategy, (_strategy)));
    }

    function _processReport(
        address _strategy
    ) internal pure returns (bytes memory) {
        return _forward(address(RELAYER), abi.encodeCall(ITKSRelayer.processReport, (address(VAULT), _strategy)));
    }

}
