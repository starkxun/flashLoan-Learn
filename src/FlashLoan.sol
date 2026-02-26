// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

// ── Aave V3 接口 ──────────────────────────────────────────────────────────────

interface IPool {
    function flashLoan(
        address receiverAddress,
        address[] calldata assets,
        uint256[] calldata amounts,
        uint256[] calldata interestRateModes, // 0 = 不开仓，仅闪电贷
        address onBehalfOf,
        bytes calldata params,
        uint16 referralCode
    ) external;
}

interface IFlashLoanSimpleReceiver {
    function executeOperation(
        address[] calldata assets,
        uint256[] calldata amounts,
        uint256[] calldata premiums,   // 手续费
        address initiator,
        bytes calldata params
    ) external returns (bool);
}

// ── 主合约 ────────────────────────────────────────────────────────────────────

/**
 * @title  SimpleFlashLoan
 * @notice 演示如何通过 Aave V3 借入 USDC，执行自定义逻辑，并还款（本金 + 手续费）
 */
contract SimpleFlashLoan is IFlashLoanSimpleReceiver, Ownable {
    using SafeERC20 for IERC20;

    // Ethereum Mainnet Aave V3 Pool
    IPool public constant AAVE_POOL =
        IPool(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2);

    event FlashLoanExecuted(
        address indexed asset,
        uint256 amount,
        uint256 premium,
        uint256 profit
    );

    constructor() Ownable(msg.sender) {}

    // ── 发起闪电贷 ────────────────────────────────────────────────────────────

    /**
     * @param asset   借入的代币地址（如 USDC）
     * @param amount  借入数量
     * @param params  传给 executeOperation 的任意数据（可编码套利参数等）
     */
    function requestFlashLoan(
        address asset,
        uint256 amount,
        bytes calldata params
    ) external onlyOwner {
        address[] memory assets   = new address[](1);
        uint256[] memory amounts  = new uint256[](1);
        uint256[] memory modes    = new uint256[](1);

        assets[0]  = asset;
        amounts[0] = amount;
        modes[0]   = 0; // 0 = 不在 Aave 开仓，必须在同一笔 tx 内还款

        // 这里的 flashLoan fork主网上函数
        AAVE_POOL.flashLoan(
            address(this), // receiverAddress
            assets,
            amounts,
            modes,
            address(this), // onBehalfOf
            params,
            0              // referralCode
        );
    }

    // ── Aave 回调 ─────────────────────────────────────────────────────────────

    /**
     * @notice Aave Pool 在放款后立即调用此函数
     *         必须在函数末尾批准 Pool 扣走 (amount + premium)
     */
    function executeOperation(
        address[] calldata assets,
        uint256[] calldata amounts,
        uint256[] calldata premiums,
        address initiator,
        bytes calldata params
    ) external override returns (bool) {
        // 安全校验：只允许 Aave Pool 调用，且发起者是本合约
        require(msg.sender == address(AAVE_POOL), "Caller is not Aave Pool");
        require(initiator == address(this),        "Initiator mismatch");

        address asset  = assets[0];
        uint256 amount = amounts[0];
        uint256 premium = premiums[0];

        // ── 在这里插入你的套利 / 清算 / 其他逻辑 ──────────────────────────
        _executeArbitrage(asset, amount, params);
        // ────────────────────────────────────────────────────────────────────

        // 计算还款金额并授权 Pool 拉款
        uint256 repayAmount = amount + premium;
        uint256 balance     = IERC20(asset).balanceOf(address(this));
        require(balance >= repayAmount, "Insufficient balance to repay");

        IERC20(asset).approve(address(AAVE_POOL), repayAmount);

        uint256 profit = balance - repayAmount;
        emit FlashLoanExecuted(asset, amount, premium, profit);

        return true;
    }

    // ── 内部：模拟套利逻辑（此处仅为占位，替换为真实业务） ──────────────────

    function _executeArbitrage(
        address asset,
        uint256 amount,
        bytes calldata /*params*/
    ) internal {
        // TODO: 例如在 DEX A 买入、DEX B 卖出，赚取差价
        // 当前仅打印日志（测试时可以用 vm.label 等辅助）
        // 确保执行完后本合约 asset 余额 >= amount + premium
    }

    // ── 工具函数 ──────────────────────────────────────────────────────────────

    /// @notice 提取合约内剩余代币利润
    function withdrawToken(address token) external onlyOwner {
        uint256 bal = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransfer(owner(), bal);
    }

    receive() external payable {}
}