// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SimpleFlashLoan} from "../src/FlashLoan.sol";

contract FlashLoanTest is Test {
    // Mainnet 地址
    address constant AAVE_POOL   = 0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2;
    address constant USDC         = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant USDC_WHALE   = 0x37305B1cD40574E4C5Ce33f8e8306Be057fD7341;

    SimpleFlashLoan flashLoan;

    function setUp() public {
        // Fork Mainnet
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"));

        flashLoan = new SimpleFlashLoan();

        // 给合约充值足够手续费（Aave V3 手续费约 0.05%）
        // 闪电贷 1,000,000 USDC → 手续费约 500 USDC
        uint256 fee = 600 * 1e6; // 600 USDC，留余量
        vm.prank(USDC_WHALE);
        IERC20(USDC).transfer(address(flashLoan), fee);
    }

    function test_flashLoan_USDC() public {
        uint256 borrowAmount = 1_000_000 * 1e6; // 1,000,000 USDC

        uint256 balBefore = IERC20(USDC).balanceOf(address(flashLoan));
        console2.log("Balance before:", balBefore / 1e6, "USDC");

        // 执行闪电贷（空 params，_executeArbitrage 是空实现）
        flashLoan.requestFlashLoan(USDC, borrowAmount, "");

        uint256 balAfter = IERC20(USDC).balanceOf(address(flashLoan));
        console2.log("Balance after: ", balAfter / 1e6, "USDC");
        console2.log("Fee paid:      ", (balBefore - balAfter) / 1e6, "USDC");

        // 还款后余额减少的部分即为手续费
        assertLt(balAfter, balBefore, "Fee should have been paid");
    }
}