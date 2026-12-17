// SPDX-License-Identifier: AGPL-3.0
pragma solidity 0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IPendleRouter {
    function swapExactSyForPtSimple(address receiver, address market, uint256 exactSyIn, uint256 minPtOut)
        external
        returns (uint256 netPtOut, uint256 netSyFee);
}

// holds the USD3 Pendle PT Maxi's SY-USD3 while SMS swaps it into the Jul-2027 PT
contract PendlePTCustodian {
    using SafeERC20 for IERC20;

    address public constant chad = 0xFEB4acf3df3cDEA7399794D0869ef76A6EfAff52;
    address public constant sms = 0x16388463d60FFE0661Cf7F1f31a7D658aC790ff7;
    address public constant strategy = 0x62ebE2ca290DB3B649c390847f8204196771B438; // USD3 Pendle PT Maxi
    address public constant market = 0x386c162c69E984876C877Cf6b75Fc2EC507B247e; // PT USD3 15JUL2027
    address public constant sy = 0xeA3BC608F32847B97965C5e1648BDFCd4C2C40d0; // SY-USD3
    address public constant router = 0x888888888889758F76e7103c6CbF23ABbF58F946; // Pendle

    // SY --> PT, sent straight to the strategy
    function swap(uint256 _amount, uint256 _minPtOut) external {
        require(msg.sender == sms, "!sms");
        IERC20(sy).forceApprove(router, _amount);
        IPendleRouter(router).swapExactSyForPtSimple(strategy, market, _amount, _minPtOut);
    }

    // the only other way out
    function sweep(address _token) external {
        require(msg.sender == chad, "!chad");
        IERC20(_token).safeTransfer(chad, IERC20(_token).balanceOf(address(this)));
    }
}
