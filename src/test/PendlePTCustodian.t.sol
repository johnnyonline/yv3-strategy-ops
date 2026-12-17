// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {Test} from "forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {PendlePTCustodian} from "../periphery/PendlePTCustodian.sol";

interface IStrategy {

    function management() external view returns (address);

    function GOV() external view returns (address);

    function SY() external view returns (address);

    function principalToken() external view returns (address);

    function markets(
        address _pt
    ) external view returns (address);

    function balanceOfPT() external view returns (uint256);

    function setMinAmountToSell(
        uint256 _minAmountToSell
    ) external;

    function rollover(
        address _newMarket
    ) external;

    function setAuction(
        address _auction
    ) external;

    function kickAuction(
        address _token
    ) external returns (uint256);

}

interface IMarket {

    function increaseObservationsCardinalityNext(
        uint16 _cardinalityNext
    ) external;

}

interface IAuctionFactory {

    function createNewAuction(
        address _want,
        address _receiver,
        address _governance
    ) external returns (address);

}

interface IAuction {

    function enable(
        address _from
    ) external;

    function sweep(
        address _token
    ) external;

    function settle(
        address _from
    ) external;

}

interface IRouter {

    function redeemPyToSy(
        address _receiver,
        address _yt,
        uint256 _netPyIn,
        uint256 _minSyOut
    ) external returns (uint256);

}

interface IOracle {

    function getPtToSyRate(
        address _market,
        uint32 _duration
    ) external view returns (uint256);

}

contract PendlePTCustodianTest is Test {

    PendlePTCustodian public custodian;

    address public constant SMS = 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7;
    address public constant YCHAD = 0xFEB4acf3df3cDEA7399794D0869ef76A6EfAff52;
    address public constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address public constant JUL_MARKET = 0x386c162c69E984876C877Cf6b75Fc2EC507B247e; // PT USD3 15JUL2027
    address public constant DEC_YT = 0x5cFfCc9DdEF0fDcf395e2eA24CA5ED5A12032706;

    IERC20 public constant JUL_PT = IERC20(0xd59836101fF3B1dfB1Da95BA541A68Ae3d5fD76E);
    IERC20 public constant DEC_PT = IERC20(0x7f47c3e6b2c00fC4eB4d5Ae50d0Ab0Ab6888Eb4D); // PT USD3 17DEC2026, expired
    IERC20 public constant SY = IERC20(0xeA3BC608F32847B97965C5e1648BDFCd4C2C40d0); // SY-USD3
    IStrategy public constant STRATEGY = IStrategy(0x62ebE2ca290DB3B649c390847f8204196771B438); // USD3 Pendle PT Maxi
    IRouter public constant ROUTER = IRouter(0x888888888889758F76e7103c6CbF23ABbF58F946);
    IOracle public constant ORACLE = IOracle(0x5542be50420E88dd7D5B4a3D488FA6ED82F6DAc2); // the strategy's
    IAuctionFactory public constant AUCTION_FACTORY = IAuctionFactory(0x55B3830B4D85e6868c73f00A2e857e9AdbF89568);

    uint256 public constant AMOUNT = 50_000e6;

    function setUp() public {
        uint256 _blockNumber = 26_651_746; // Caching for faster tests
        vm.selectFork(vm.createFork(vm.envString("ETH_RPC_URL"), _blockNumber));

        custodian = new PendlePTCustodian();

        // The SMS's `prepare_usd3_pt_roll`, then yChad's `rollover_usd3_pendle_pt_maxi`
        vm.startPrank(SMS);
        IMarket(JUL_MARKET).increaseObservationsCardinalityNext(165);
        STRATEGY.setMinAmountToSell(type(uint256).max);
        vm.stopPrank();
        vm.prank(YCHAD);
        STRATEGY.rollover(JUL_MARKET);

        // The SMS's `roll_usd3_pt`: the expired PT leaves the strategy through an auction and is redeemed to SY,
        // which goes to the custodian
        uint256 _expiredPt = DEC_PT.balanceOf(address(STRATEGY));
        vm.startPrank(SMS);
        STRATEGY.setMinAmountToSell(1000);
        IAuction _auction = IAuction(AUCTION_FACTORY.createNewAuction(USDC, address(STRATEGY), SMS));
        _auction.enable(address(DEC_PT));
        STRATEGY.setAuction(address(_auction));
        STRATEGY.kickAuction(address(DEC_PT));
        _auction.sweep(address(DEC_PT));
        _auction.settle(address(DEC_PT));
        DEC_PT.approve(address(ROUTER), _expiredPt);
        ROUTER.redeemPyToSy(address(custodian), DEC_YT, _expiredPt, 0);
        vm.stopPrank();
    }

    function test_setUp() public {
        // The custodian's hardcoded addresses are the strategy's own
        assertEq(custodian.strategy(), address(STRATEGY));
        assertEq(custodian.sms(), STRATEGY.management());
        assertEq(custodian.chad(), STRATEGY.GOV());
        assertEq(custodian.sy(), STRATEGY.SY());
        assertEq(custodian.market(), STRATEGY.markets(STRATEGY.principalToken()));
        assertEq(custodian.router(), address(ROUTER));
        assertEq(STRATEGY.principalToken(), address(JUL_PT));

        // The SY is at the custodian and the SMS holds nothing
        assertGt(SY.balanceOf(address(custodian)), 560_000e6);
        assertEq(SY.balanceOf(SMS), 0);
        assertEq(DEC_PT.balanceOf(SMS), 0);
        assertEq(DEC_PT.balanceOf(address(STRATEGY)), 0);
    }

    function test_swap() public {
        uint256 _sy = SY.balanceOf(address(custodian));
        uint256 _minPtOut = _twapPt(AMOUNT) * 9950 / 10_000;

        vm.prank(SMS);
        custodian.swap(AMOUNT, _minPtOut);

        // The strategy got the PT and counts it, and the custodian spent exactly the amount
        assertGe(JUL_PT.balanceOf(address(STRATEGY)), _minPtOut);
        assertEq(STRATEGY.balanceOfPT(), JUL_PT.balanceOf(address(STRATEGY)));
        assertEq(JUL_PT.balanceOf(address(custodian)), 0);
        assertEq(SY.balanceOf(address(custodian)), _sy - AMOUNT);
        assertEq(SY.allowance(address(custodian), address(ROUTER)), 0);
    }

    function test_swap_minPtOut() public {
        // The swap costs about 32 bps, so asking for the TWAP amount must fail
        uint256 _minPtOut = _twapPt(AMOUNT);

        vm.prank(SMS);
        vm.expectRevert("Slippage: INSUFFICIENT_PT_OUT");
        custodian.swap(AMOUNT, _minPtOut);
    }

    function test_swap_notSms() public {
        vm.expectRevert(bytes("!sms"));
        custodian.swap(AMOUNT, 0);

        vm.prank(YCHAD);
        vm.expectRevert(bytes("!sms"));
        custodian.swap(AMOUNT, 0);
    }

    function test_sweep() public {
        uint256 _sy = SY.balanceOf(address(custodian));

        vm.prank(YCHAD);
        custodian.sweep(address(SY));

        assertEq(SY.balanceOf(address(custodian)), 0);
        assertEq(SY.balanceOf(YCHAD), _sy);
    }

    function test_sweep_notChad() public {
        vm.expectRevert("!chad");
        custodian.sweep(address(SY));

        vm.prank(SMS);
        vm.expectRevert("!chad");
        custodian.sweep(address(SY));
    }

    // The PT the strategy's oracle expects for an amount of SY (30-min TWAP)
    function _twapPt(
        uint256 _amount
    ) internal view returns (uint256) {
        return _amount * 1e18 / ORACLE.getPtToSyRate(JUL_MARKET, 1800);
    }

}
