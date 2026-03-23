# Aave V3 Flash Loan 学习项目

> 基于 Foundry + Solidity 的闪电贷入门实现，使用 Aave V3 主网 Fork 测试。

---

## 目录

- [什么是闪电贷](#一什么是闪电贷)
- [flashLoan() 参数详解](#二flashloan-参数详解)
- [executeOperation() 参数详解](#三executeoperation-参数详解)
- [Fork 主网测试](#四fork-主网测试)
- [安全注意事项](#五安全注意事项)
- [项目结构与快速上手](#六项目结构与快速上手)

---

## 一、什么是闪电贷

闪电贷（Flash Loan）是 DeFi 特有的一种无抵押贷款机制。其核心特性是：**借款和还款必须在同一笔交易（Transaction）中完成**。如果还款失败，整笔交易会被 EVM 自动回滚（revert），协议不会有任何资金损失。

这意味着你可以在没有任何初始资金的情况下，借出数百万美元的资产，利用这笔钱执行套利、清算或其他操作，最后归还本金和手续费——全程在一个区块内完成。

### 执行流程

```
① 你调用 requestFlashLoan()
      ↓
② Aave Pool 将借款金额转入你的合约
      ↓
③ Aave 回调你合约的 executeOperation()
      ↓
④ 你在 executeOperation() 中执行套利 / 清算等业务逻辑
      ↓
⑤ 你的合约授权 Aave Pool 扣走 amount + premium（本金 + 手续费）
      ↓
⑥ 余额不足 → 整笔交易 revert，资金安全归还
```

整个过程是原子的，要么全部成功，要么全部回滚。

---

## 二、flashLoan() 参数详解

Aave V3 的 `flashLoan` 函数签名：

```solidity
function flashLoan(
    address  receiverAddress,
    address[] calldata assets,
    uint256[] calldata amounts,
    uint256[] calldata interestRateModes,
    address  onBehalfOf,
    bytes    calldata params,
    uint16   referralCode
) external;
```

| 参数名 | 类型 | 说明 |
|--------|------|------|
| `receiverAddress` | `address` | 接收借款并实现 `executeOperation()` 的合约地址，通常填 `address(this)` |
| `assets` | `address[]` | 要借入的代币地址数组，支持同时借多种资产，例如 `[USDC, WETH]` |
| `amounts` | `uint256[]` | 对应每种代币要借入的数量，顺序必须与 `assets` 一一对应 |
| `interestRateModes` | `uint256[]` | 还款模式：`0` = 闪电贷（必须同 tx 还款），`1`/`2` = 开仓（转为正常贷款）。通常填 `0` |
| `onBehalfOf` | `address` | 仅在 `interestRateMode != 0` 时有意义，表示开仓记在谁名下。闪电贷填 `address(this)` 即可 |
| `params` | `bytes` | 任意自定义数据，会被原样传入 `executeOperation()`，可用来传套利参数、目标合约地址等 |
| `referralCode` | `uint16` | 推荐码，普通用户填 `0` 即可 |

---

## 三、executeOperation() 参数详解

Aave 在放款后会立即回调你合约的 `executeOperation()`：

```solidity
function executeOperation(
    address[] calldata assets,
    uint256[] calldata amounts,
    uint256[] calldata premiums,
    address  initiator,
    bytes    calldata params
) external returns (bool);
```

| 参数名 | 说明 |
|--------|------|
| `assets` | 借入的代币地址数组，与 `flashLoan()` 中的 `assets` 相同 |
| `amounts` | 实际借入的数量，与 `flashLoan()` 中的 `amounts` 相同 |
| `premiums` | 每种资产需要支付的手续费。Aave V3 手续费约为 **0.05%（5 bps）** |
| `initiator` | 发起这笔闪电贷的地址。安全校验时需确认它是 `address(this)`，防止他人触发你的回调 |
| `params` | 透传自 `flashLoan()` 的自定义数据，可在此处 `abi.decode()` 解析 |

### 还款计算

在 `executeOperation()` 结束前，必须授权 Aave Pool 扣走足额资金：

```solidity
uint256 repayAmount = amounts[0] + premiums[0];
IERC20(assets[0]).safeApprove(address(AAVE_POOL), repayAmount);
```

只要合约内余额 `>= repayAmount`，交易就能成功。**利润 = 余额 - repayAmount**。

---

## 四、Fork 主网测试

### 什么是 Fork 测试

Fork 测试是指：在本地模拟一条与真实区块链状态一致的链，然后在这条本地链上跑测试。

以太坊主网上有 Aave Pool、USDC、各种 DeFi 协议，它们的合约代码和存储状态都是真实的。如果直接在空白的本地链上测试，这些合约根本不存在。Fork 测试解决了这个问题——它把主网某个区块的状态「复制」到本地，让你可以和真实合约交互，但不会影响真实主网。

### 两种 Fork 方式

**方式一：命令行指定**

```bash
forge test --fork-url $MAINNET_RPC_URL -vvv
```

**方式二：代码内 Fork（推荐）**

在 `setUp()` 中调用，不需要每次在命令行指定：

```solidity
function setUp() public {
    // Fork 最新区块
    vm.createSelectFork(vm.envString("MAINNET_RPC_URL"));

    // 也可以指定特定区块号，确保测试结果可复现
    // vm.createSelectFork(vm.envString("MAINNET_RPC_URL"), 19_000_000);
}
```

### vm.prank 与 Whale 地址

Fork 测试中合约状态是真实的，但你没有真实的 USDC。解决方案是用 `vm.prank()` 冒充一个持有大量 USDC 的地址（称为 **Whale**）进行转账：

```solidity
address USDC_WHALE = 0x37305B1cD40574E4C5Ce33f8e8306Be057fD7341;

vm.prank(USDC_WHALE);  // 下一笔调用将以 USDC_WHALE 的身份发出
IERC20(USDC).transfer(address(flashLoan), 600e6);  // 转 600 USDC 作为手续费储备
```

Whale 地址可以在 [Etherscan 代币持有者排名](https://etherscan.io/token/0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48#balances) 中找到。

### 常用 Cheatcode 速查

| API | 用途 |
|-----|------|
| `vm.createSelectFork(url)` | Fork 主网最新区块并激活 |
| `vm.createSelectFork(url, blockNumber)` | Fork 指定区块，测试结果可复现 |
| `vm.prank(addr)` | 冒充 addr，仅对下一次调用生效 |
| `vm.startPrank(addr)` | 开始持续冒充 addr |
| `vm.stopPrank()` | 停止冒充 |
| `vm.deal(addr, amount)` | 直接设置 addr 的 ETH 余额 |
| `deal(token, addr, amount)` | 直接设置 addr 的 ERC20 余额（forge-std） |
| `vm.envString(key)` | 从环境变量读取字符串（如 RPC URL） |
| `vm.label(addr, name)` | 给地址打标签，方便在 trace 中识别 |

---

## 五、安全注意事项

从审计角度来看，实现闪电贷合约时需要注意以下几点：

**回调来源校验**：`executeOperation()` 必须验证 `msg.sender == AAVE_POOL`，否则任何人都可以直接调用你的回调，触发恶意逻辑。

**发起者校验**：验证 `initiator == address(this)`，防止其他人借助你的合约发起闪电贷。

**approve 兼容性**：`safeApprove` 对部分代币（如 USDT）有兼容问题，建议先 `approve(0)` 再 `approve(amount)`，或使用 `forceApprove`：

```solidity
IERC20(asset).safeApprove(address(AAVE_POOL), 0);
IERC20(asset).safeApprove(address(AAVE_POOL), repayAmount);
```

**重入风险**：`executeOperation()` 是外部调用，如果合约状态更新不规范，存在重入风险。遵循 Checks-Effects-Interactions 模式。

**价格操纵**：闪电贷可以在单笔 tx 内大幅改变 AMM 池子的 spot price，依赖即时价格的协议都可能被操纵。这是最常见的闪电贷攻击手法。

---

## 六、项目结构与快速上手

### 项目结构

```
flashloan-demo/
├── src/
│   └── FlashLoan.sol          # 主合约
├── test/
│   └── FlashLoan.t.sol        # Fork 测试
├── lib/
│   └── openzeppelin-contracts/
├── .env                       # 环境变量
├── .gitignore
├── remappings.txt
└── foundry.toml
```

### 安装依赖

```bash
forge init flashloan-demo && cd flashloan-demo
forge install OpenZeppelin/openzeppelin-contracts
```

### remappings.txt

```
@openzeppelin/=lib/openzeppelin-contracts/
```

### 环境变量

创建 `.env` 文件，填入你的 RPC 节点地址：

```bash
MAINNET_RPC_URL=https://eth-mainnet.g.alchemy.com/v2/YOUR_API_KEY
```

### 运行测试

```bash
source .env
forge test --match-test test_flashLoan_USDC -vvv
```

### 主网合约地址（Ethereum Mainnet）

| 合约 | 地址 |
|------|------|
| Aave V3 Pool | `0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2` |
| USDC | `0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48` |

完整地址列表参考 [Aave 官方文档](https://docs.aave.com/developers/deployed-contracts/v3-mainnet/ethereum)

相关连接： [Defi-PoC-lab: 闪电贷攻击](https://starkxuns-organization.gitbook.io/defi-poc-lab/flashloan-based-attack-chains/shan-dian-dai-zu-he-gong-ji)
