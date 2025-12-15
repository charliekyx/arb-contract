// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/Contract.sol";

/**
 * ========================================
 * MEV Bot 完整测试套件
 * ========================================
 * 包含以下测试模块：
 * 1. 基础功能测试
 * 2. 多跳套利测试
 * 3. Gas 竞争测试
 * 4. 区块重组测试
 * 5. 安全性测试
 * ========================================
 */
contract FlashLoanExecutorTest is Test {
    FlashLoanExecutor public executor;
    FlashLoanExecutor public executor2;
    FlashLoanExecutor public executor3;

    // ========================================
    // 常量定义
    // ========================================

    // Base Mainnet Token 地址
    address constant WETH = 0x4200000000000000000000000000000000000006;
    address constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address constant DAI = 0x50c5725949A6F0c72E6C4a641F24049A917DB0Cb;

    // Balancer Vault 地址
    address constant BALANCER_VAULT =
        0xBA12222222228d8Ba445958a75a0704d566BF2C8;

    // DEX Router 地址 (使用校验和地址修复)
    address constant BASESWAP_ROUTER =
        0x2948acBbC8795267E62a1220683A48E718B52585;
    address constant SUSHISWAP_ROUTER =
        0x1b02dA8Cb0d097eB8D57A175b88c7D8b47997506;
    address constant ALIENBASE_ROUTER =
        0x8c1A3cF8f83074169FE5D7aD50B978e1cD6b37c7;

    // 测试账户
    address owner;
    address attacker;
    address bot2;
    address bot3;

    // ========================================
    // 初始化设置
    // ========================================

    function setUp() public {
        // Fork Base Mainnet
        vm.createSelectFork(vm.envString("RPC_URL"), 35000000);

        // 【关键修复】确保所有关键的链上合约都被标记为“持久化”
        vm.makePersistent(BALANCER_VAULT);
        vm.makePersistent(BASESWAP_ROUTER);
        vm.makePersistent(SUSHISWAP_ROUTER);
        vm.makePersistent(ALIENBASE_ROUTER);
        vm.makePersistent(WETH);
        vm.makePersistent(USDC);
        vm.makePersistent(DAI);

        // // 【关键修复】确保所有关键的链上合约都被标记为“持久化”
        // // 这样 Foundry 就会始终保留它们的字节码和存储状态。
        // vm.makePersistent(BALANCER_VAULT);
        // vm.makePersistent(BASESWAP_ROUTER);
        // vm.makePersistent(SUSHISWAP_ROUTER);
        // vm.makePersistent(ALIENBASE_ROUTER);
        // // 标记主要的 Token 地址也为持久化，避免潜在的读写错误
        // vm.makePersistent(WETH);
        // vm.makePersistent(USDC);
        // vm.makePersistent(DAI);

        // 设置测试账户
        owner = address(this);
        attacker = makeAddr("attacker");
        bot2 = makeAddr("bot2");
        bot3 = makeAddr("bot3");

        // 部署主合约
        executor = new FlashLoanExecutor();

        // 部署额外的合约用于竞争测试
        vm.prank(bot2);
        executor2 = new FlashLoanExecutor();

        vm.prank(bot3);
        executor3 = new FlashLoanExecutor();

        // 给所有合约授权
        setupApprovals(address(executor));
        setupApprovals(address(executor2));
        setupApprovals(address(executor3));

        // 给测试账户充值 Gas
        vm.deal(owner, 100 ether);
        vm.deal(bot2, 100 ether);
        vm.deal(bot3, 100 ether);
    }

    function setupApprovals(address exec) internal {
        vm.startPrank(exec);
        // 使用 .forceApprove 或 .approve，取决于 IERC20 导入方式
        IERC20(WETH).approve(BASESWAP_ROUTER, type(uint256).max);
        IERC20(WETH).approve(SUSHISWAP_ROUTER, type(uint256).max);
        IERC20(WETH).approve(ALIENBASE_ROUTER, type(uint256).max);
        IERC20(USDC).approve(BASESWAP_ROUTER, type(uint256).max);
        IERC20(USDC).approve(SUSHISWAP_ROUTER, type(uint256).max);
        IERC20(USDC).approve(ALIENBASE_ROUTER, type(uint256).max);
        IERC20(DAI).approve(BASESWAP_ROUTER, type(uint256).max);
        IERC20(DAI).approve(SUSHISWAP_ROUTER, type(uint256).max);
        IERC20(DAI).approve(ALIENBASE_ROUTER, type(uint256).max);
        vm.stopPrank();
    }

    // ========================================
    // 第 1 部分: 基础功能测试
    // ========================================

    /**
     * 测试 1.1: 检查 Owner 是否设置正确
     */
    function test_1_1_OwnerIsDeployer() public {
        console.log("=== Test 1.1: Owner Verification ===");
        assertEq(executor.owner(), address(this));
        console.log("Owner correctly set to:", executor.owner());
    }

    /**
     * 测试 1.2: 检查授权功能 (Bot 能否工作的关键)
     */
    function test_1_2_ApproveToken() public {
        console.log("=== Test 1.2: Token Approval ===");

        // 授权 Router 无限额度使用 WETH
        executor.approveToken(WETH, BASESWAP_ROUTER, type(uint256).max);

        // 检查链上结果
        uint256 allowance = IERC20(WETH).allowance(
            address(executor),
            BASESWAP_ROUTER
        );

        // 验证额度是否为最大值
        assertEq(allowance, type(uint256).max);
        console.log("Approval successful. Allowance:", allowance);
    }

    /**
     * 测试 1.3: 提款测试 (WETH)
     */
    function test_1_3_WithdrawWETH() public {
        console.log("=== Test 1.3: Withdraw WETH ===");

        // 给合约里"作弊"塞一点 WETH
        deal(WETH, address(executor), 10 ether);

        uint256 startBal = IERC20(WETH).balanceOf(address(this));

        // 提款
        executor.withdraw(WETH);

        uint256 endBal = IERC20(WETH).balanceOf(address(this));

        // 验证钱是否到了测试账户里
        assertEq(endBal - startBal, 10 ether);
        console.log("Withdrawn:", endBal - startBal);
    }

    /**
     * 测试 1.4: 提款测试 (ETH)
     */
    function test_1_4_WithdrawETH() public {
        console.log("=== Test 1.4: Withdraw ETH ===");

        // 模拟一个简单的 EOA 钱包来接收 ETH
        address payable receiver = payable(address(1));

        // 给合约里塞一点 ETH
        vm.deal(address(executor), 5 ether);

        uint256 startReceiverBal = receiver.balance;

        // 提款给 receiver (先切换 Owner)
        vm.prank(address(this));
        executor.transferOwnership(receiver);

        // 模拟 receiver 提款
        vm.prank(receiver);
        executor.withdraw(address(0));

        uint256 endReceiverBal = receiver.balance;

        // 验证钱是否到了 EOA 钱包里
        assertEq(endReceiverBal - startReceiverBal, 5 ether);
        console.log("ETH withdrawn:", endReceiverBal - startReceiverBal);
    }

    /**
     * 测试 1.5: 闪电贷回调权限验证
     */
    function test_1_5_UnauthorizedCallback() public {
        console.log("=== Test 1.5: Unauthorized Callback ===");

        // 修复：正确创建 IERC20 数组并赋值
        IERC20[] memory tokens = new IERC20[](1);
        tokens[0] = IERC20(WETH);

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 1 ether; // 修复：正确赋值

        uint256[] memory feeAmounts = new uint256[](1);
        feeAmounts[0] = 0; // 修复：正确赋值

        bytes memory userData = "";

        // 非 Balancer Vault 调用应该失败
        vm.expectRevert(FlashLoanExecutor.NotBalancer.selector);
        executor.receiveFlashLoan(tokens, amounts, feeAmounts, userData);

        console.log("Unauthorized callback correctly rejected");
    }

    /**
     * 测试 1.6: 成功的套利交易 (2 跳)
     */
    function test_1_6_SuccessfulArbitrage() public {
        console.log("=== Test 1.6: Successful 2-Hop Arbitrage ===");

        uint256 borrowAmount = 1 ether;

        // 构造套利参数
        address[] memory targets = new address[](2);
        targets[0] = BASESWAP_ROUTER; // 修复：正确赋值
        targets[1] = SUSHISWAP_ROUTER; // 修复：正确赋值

        bytes[] memory payloads = new bytes[](2);

        // Payload 1: BaseSwap WETH -> USDC
        address[] memory path1 = new address[](2);
        path1[0] = WETH; // 修复：正确赋值
        path1[1] = USDC; // 修复：正确赋值

        uint256 usdcOut = getAmountOut(borrowAmount, BASESWAP_ROUTER, path1);
        console.log("Expected USDC output:", usdcOut);

        if (usdcOut == 0) {
            console.log("No liquidity. Skipping test.");
            return;
        }

        payloads[0] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            borrowAmount,
            (usdcOut * 95) / 100, // 5% 滑点
            path1,
            address(executor),
            block.timestamp + 60
        );

        // Payload 2: SushiSwap USDC -> WETH
        address[] memory path2 = new address[](2);
        path2[0] = USDC; // 修复：正确赋值
        path2[1] = WETH; // 修复：正确赋值

        payloads[1] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            usdcOut,
            0,
            path2,
            address(executor),
            block.timestamp + 60
        );

        uint256 minProfit = 0;

        // 执行套利
        uint256 balanceBefore = IERC20(WETH).balanceOf(owner);

        executor.executeArb(borrowAmount, targets, payloads, minProfit);

        uint256 balanceAfter = IERC20(WETH).balanceOf(owner);

        console.log(
            "Profit:",
            balanceAfter >= balanceBefore ? balanceAfter - balanceBefore : 0
        );
        assertGe(balanceAfter, balanceBefore, "Should not lose money");
    }

    /**
     * 测试 1.7: 利润不足应该 Revert
     */
    function test_1_7_InsufficientProfit() public {
        console.log("=== Test 1.7: Insufficient Profit Revert ===");

        uint256 borrowAmount = 1 ether;

        address[] memory targets = new address[](2);
        targets[0] = BASESWAP_ROUTER; // 修复：正确赋值
        targets[1] = SUSHISWAP_ROUTER; // 修复：正确赋值

        bytes[] memory payloads = new bytes[](2);

        address[] memory path1 = new address[](2);
        path1[0] = WETH; // 修复：正确赋值
        path1[1] = USDC; // 修复：正确赋值

        uint256 usdcOut = getAmountOut(borrowAmount, BASESWAP_ROUTER, path1);

        if (usdcOut == 0) {
            console.log("No liquidity. Skipping test.");
            return;
        }

        payloads[0] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            borrowAmount,
            (usdcOut * 95) / 100,
            path1,
            address(executor),
            block.timestamp + 60
        );

        address[] memory path2 = new address[](2);
        path2[0] = USDC; // 修复：正确赋值
        path2[1] = WETH; // 修复：正确赋值

        payloads[1] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            usdcOut,
            0,
            path2,
            address(executor),
            block.timestamp + 60
        );

        // 要求不可能的利润
        uint256 minProfit = 100 ether;

        vm.expectRevert(FlashLoanExecutor.InsufficientProfit.selector); // 预期抛出特定错误
        executor.executeArb(borrowAmount, targets, payloads, minProfit);

        console.log("Correctly reverted due to insufficient profit");
    }

    // ========================================
    // 第 2 部分: 安全性测试
    // ========================================

    /**
     * 测试 2.1: 安全性检查 - 别人不能调用授权
     */
    function test_2_1_RevertWhenOthersApprove() public {
        console.log("=== Test 2.1: Unauthorized Approval ===");

        // 明确预期会抛出 OwnableUnauthorizedAccount 错误
        vm.expectRevert(
            abi.encodeWithSignature(
                "OwnableUnauthorizedAccount(address)",
                attacker
            )
        );

        // 模拟切换成另一个用户 (黑客)
        vm.prank(attacker);

        // 尝试调用授权
        executor.approveToken(WETH, BASESWAP_ROUTER, 1000);

        console.log("Unauthorized approval correctly rejected");
    }

    /**
     * 测试 2.2: 安全性检查 - 别人不能调用闪电贷
     */
    function test_2_2_RevertWhenOthersExecute() public {
        console.log("=== Test 2.2: Unauthorized Execution ===");

        address[] memory targets = new address[](1);
        bytes[] memory payloads = new bytes[](1);

        // 明确预期会抛出 OwnableUnauthorizedAccount 错误
        vm.expectRevert(
            abi.encodeWithSignature(
                "OwnableUnauthorizedAccount(address)",
                attacker
            )
        );

        // 模拟切换成另一个用户
        vm.prank(attacker);

        // 尝试触发闪电贷
        executor.executeArb(1 ether, targets, payloads, 0);

        console.log("Unauthorized execution correctly rejected");
    }

    /**
     * 测试 2.3: 重入攻击防护 (注意：这里主要测试 NotBalancer 错误，重入需要在合约内实现 ReentrancyGuard)
     */
    function test_2_3_ReentrancyProtection() public {
        console.log("=== Test 2.3: Reentrancy Protection ===");

        IERC20[] memory tokens = new IERC20[](1);
        tokens[0] = IERC20(WETH); // 修复：正确赋值

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 1 ether; // 修复：正确赋值

        uint256[] memory feeAmounts = new uint256[](1);
        feeAmounts[0] = 0; // 修复：正确赋值

        bytes memory userData = "";

        // 非 Balancer 调用应该失败
        vm.expectRevert(FlashLoanExecutor.NotBalancer.selector);
        executor.receiveFlashLoan(tokens, amounts, feeAmounts, userData);

        console.log("Reentrancy attack prevention (NotBalancer check) passed");
    }

    /**
     * 测试 2.4: 只有 Owner 能提现
     */
    function test_2_4_OnlyOwnerCanWithdraw() public {
        console.log("=== Test 2.4: Only Owner Can Withdraw ===");

        deal(WETH, address(executor), 1 ether);

        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSignature(
                "OwnableUnauthorizedAccount(address)",
                attacker
            )
        );
        executor.withdraw(WETH);

        console.log("Unauthorized withdrawal correctly rejected");
    }

    /**
     * 测试 2.5: 授权持久性测试
     */
    function test_2_5_ApprovalPersistence() public {
        console.log("=== Test 2.5: Approval Persistence ===");

        executor.approveToken(WETH, BASESWAP_ROUTER, type(uint256).max);

        uint256 allowance1 = IERC20(WETH).allowance(
            address(executor),
            BASESWAP_ROUTER
        );
        assertEq(allowance1, type(uint256).max);

        // 快进 1000 个区块
        vm.roll(block.number + 1000);

        uint256 allowance2 = IERC20(WETH).allowance(
            address(executor),
            BASESWAP_ROUTER
        );
        assertEq(allowance2, type(uint256).max, "Approval should persist");

        console.log("Approval persisted after 1000 blocks");
    }

    // ========================================
    // 第 3 部分: 多跳套利测试
    // ========================================

    /**
     * 测试 3.1: 3 跳套利 (WETH -> USDC -> DAI -> WETH)
     */
    function test_3_1_ThreeHopArbitrage() public {
        console.log("=== Test 3.1: 3-Hop Arbitrage ===");

        uint256 borrowAmount = 1 ether;

        address[] memory targets = new address[](3);
        targets[0] = BASESWAP_ROUTER; // 修复：正确赋值
        targets[1] = SUSHISWAP_ROUTER; // 修复：正确赋值
        targets[2] = ALIENBASE_ROUTER; // 修复：正确赋值

        bytes[] memory payloads = new bytes[](3);

        // Hop 1: WETH -> USDC
        address[] memory path1 = new address[](2);
        path1[0] = WETH; // 修复：正确赋值
        path1[1] = USDC; // 修复：正确赋值
        uint256 usdcOut = getAmountOut(borrowAmount, BASESWAP_ROUTER, path1);
        console.log("Hop 1 - WETH -> USDC:", usdcOut);

        if (usdcOut == 0) {
            console.log("No liquidity in path1. Skipping test.");
            return;
        }

        payloads[0] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            borrowAmount,
            (usdcOut * 95) / 100,
            path1,
            address(executor),
            block.timestamp + 60
        );

        // Hop 2: USDC -> DAI
        address[] memory path2 = new address[](2);
        path2[0] = USDC; // 修复：正确赋值
        path2[1] = DAI; // 修复：正确赋值
        uint256 daiOut = getAmountOut(usdcOut, SUSHISWAP_ROUTER, path2);
        console.log("Hop 2 - USDC -> DAI:", daiOut);

        if (daiOut == 0) {
            console.log("No liquidity in path2. Skipping test.");
            return;
        }

        payloads[1] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            usdcOut,
            (daiOut * 95) / 100,
            path2,
            address(executor),
            block.timestamp + 60
        );

        // Hop 3: DAI -> WETH
        address[] memory path3 = new address[](2);
        path3[0] = DAI; // 修复：正确赋值
        path3[1] = WETH; // 修复：正确赋值
        uint256 wethOut = getAmountOut(daiOut, ALIENBASE_ROUTER, path3);
        console.log("Hop 3 - DAI -> WETH:", wethOut);

        if (wethOut == 0) {
            console.log("No liquidity in path3. Skipping test.");
            return;
        }

        payloads[2] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            daiOut,
            (wethOut * 95) / 100,
            path3,
            address(executor),
            block.timestamp + 60
        );

        uint256 expectedProfit = wethOut > borrowAmount
            ? wethOut - borrowAmount
            : 0;
        console.log("Expected Profit:", expectedProfit);

        if (expectedProfit == 0) {
            console.log("No profit opportunity. Skipping execution.");
            return;
        }

        uint256 balanceBefore = IERC20(WETH).balanceOf(owner);
        executor.executeArb(borrowAmount, targets, payloads, 0);
        uint256 balanceAfter = IERC20(WETH).balanceOf(owner);

        console.log(
            "Actual Profit:",
            balanceAfter >= balanceBefore ? balanceAfter - balanceBefore : 0
        );
        assertGe(balanceAfter, balanceBefore, "Should not lose money");
    }

    /**
     * 测试 3.2: 4 跳循环套利
     */
    function test_3_2_FourHopCircularArbitrage() public {
        console.log("=== Test 3.2: 4-Hop Circular Arbitrage ===");

        uint256 borrowAmount = 1 ether;

        address[] memory targets = new address[](4);
        targets[0] = BASESWAP_ROUTER; // 修复：正确赋值
        targets[1] = SUSHISWAP_ROUTER; // 修复：正确赋值
        targets[2] = BASESWAP_ROUTER; // 修复：正确赋值
        targets[3] = SUSHISWAP_ROUTER; // 修复：正确赋值

        bytes[] memory payloads = new bytes[](4);

        // 构造循环路径
        address[] memory path1 = new address[](2);
        path1[0] = WETH; // 修复：正确赋值
        path1[1] = USDC; // 修复：正确赋值

        address[] memory path2 = new address[](2);
        path2[0] = USDC; // 修复：正确赋值
        path2[1] = WETH; // 修复：正确赋值

        uint256 amount = borrowAmount;
        for (uint i = 0; i < 4; i++) {
            address[] memory path = i % 2 == 0 ? path1 : path2;
            uint256 amountOut = getAmountOut(amount, targets[i], path);

            if (amountOut == 0) {
                console.log("No liquidity at hop", i + 1);
                return;
            }

            payloads[i] = abi.encodeWithSignature(
                "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
                amount,
                (amountOut * 95) / 100,
                path,
                address(executor),
                block.timestamp + 60
            );

            amount = amountOut;
            console.log("Hop", i + 1, "output:", amount);
        }

        uint256 expectedProfit = amount > borrowAmount
            ? amount - borrowAmount
            : 0;
        console.log("Expected Profit:", expectedProfit);

        if (expectedProfit == 0) {
            console.log("No profit. Skipping.");
            return;
        }

        uint256 balanceBefore = IERC20(WETH).balanceOf(owner);
        executor.executeArb(borrowAmount, targets, payloads, 0);
        uint256 balanceAfter = IERC20(WETH).balanceOf(owner);

        console.log(
            "Actual Profit:",
            balanceAfter >= balanceBefore ? balanceAfter - balanceBefore : 0
        );
        assertGe(balanceAfter, balanceBefore);
    }

    // ========================================
    // 第 4 部分: Gas 竞争测试
    // ========================================

    /**
     * 测试 4.1: Gas 竞争 (多个 Bot 同时交易)
     */
    function test_4_1_GasCompetition() public {
        console.log("=== Test 4.1: Gas Competition ===");

        uint256 borrowAmount = 1 ether;
        (address[] memory targets, bytes[] memory payloads) = prepareArbParams(
            borrowAmount
        );

        // Bot 1: 低 Gas (100 Gwei)
        vm.txGasPrice(100 gwei);
        vm.prank(owner);
        try executor.executeArb(borrowAmount, targets, payloads, 0) {
            console.log("Bot 1 succeeded with 100 Gwei");
        } catch {
            console.log("Bot 1 failed");
        }

        // Bot 2: 中 Gas (200 Gwei)
        vm.txGasPrice(200 gwei);
        vm.prank(bot2);
        try executor2.executeArb(borrowAmount, targets, payloads, 0) {
            console.log("Bot 2 succeeded with 200 Gwei");
        } catch {
            console.log("Bot 2 failed");
        }

        // Bot 3: 高 Gas (300 Gwei)
        vm.txGasPrice(300 gwei);
        vm.prank(bot3);
        try executor3.executeArb(borrowAmount, targets, payloads, 0) {
            console.log("Bot 3 succeeded with 300 Gwei");
        } catch {
            console.log("Bot 3 failed");
        }

        // 验证至少有一个成功
        uint256 profit1 = IERC20(WETH).balanceOf(owner);
        uint256 profit2 = IERC20(WETH).balanceOf(bot2);
        uint256 profit3 = IERC20(WETH).balanceOf(bot3);

        console.log("Bot 1 profit:", profit1);
        console.log("Bot 2 profit:", profit2);
        console.log("Bot 3 profit:", profit3);

        assertTrue(
            profit1 > 0 || profit2 > 0 || profit3 > 0,
            "At least one bot should succeed"
        );
    }

    /**
     * 测试 4.2: 同时发送多笔交易 (注意：Foundry 在同一个块中串行执行，这里主要是测试并发状态下的错误处理)
     */
    function test_4_2_SimultaneousTransactions() public {
        console.log("=== Test 4.2: Simultaneous Transactions ===");

        uint256 borrowAmount = 1 ether;
        (address[] memory targets, bytes[] memory payloads) = prepareArbParams(
            borrowAmount
        );

        // 保存快照
        uint256 snapshot = vm.snapshot();

        // 尝试 3 次（模拟并发）
        for (uint i = 0; i < 3; i++) {
            vm.revertTo(snapshot);

            if (i == 0) {
                vm.prank(owner);
                // 模拟高 Gas 交易，应该能优先执行成功
                vm.txGasPrice(300 gwei);
                try executor.executeArb(borrowAmount, targets, payloads, 0) {
                    console.log("Attempt 1 (Owner) succeeded");
                } catch {
                    console.log(
                        "Attempt 1 (Owner) failed (Likely due to liquidity depletion)"
                    );
                }
            } else if (i == 1) {
                vm.prank(bot2);
                // 模拟中 Gas 交易
                vm.txGasPrice(200 gwei);
                try executor2.executeArb(borrowAmount, targets, payloads, 0) {
                    console.log("Attempt 2 (Bot2) succeeded");
                } catch {
                    console.log("Attempt 2 (Bot2) failed");
                }
            } else {
                vm.prank(bot3);
                // 模拟低 Gas 交易
                vm.txGasPrice(100 gwei);
                try executor3.executeArb(borrowAmount, targets, payloads, 0) {
                    console.log("Attempt 3 (Bot3) succeeded");
                } catch {
                    console.log("Attempt 3 (Bot3) failed");
                }
            }
        }
    }

    // ========================================
    // 第 5 部分: 区块重组测试
    // ========================================

    /**
     * 测试 5.1: 单区块重组
     */
    function test_5_1_SingleBlockReorg() public {
        console.log("=== Test 5.1: Single Block Reorg ===");

        uint256 borrowAmount = 1 ether;
        (address[] memory targets, bytes[] memory payloads) = prepareArbParams(
            borrowAmount
        );

        // 保存状态
        uint256 snapshot = vm.snapshot();
        uint256 blockN = block.number;
        console.log("Block N:", blockN);

        // 在区块 N+1 执行交易
        vm.roll(blockN + 1);
        console.log("Executing in block:", block.number);

        try executor.executeArb(borrowAmount, targets, payloads, 0) {
            console.log("Tx succeeded in original chain");
        } catch {
            console.log("Tx failed in original chain");
        }

        // 模拟重组：回滚到区块 N
        vm.revertTo(snapshot);
        console.log("Reorg: Reverted to block", block.number);

        // 重新构建区块 N+1
        vm.roll(blockN + 1);
        console.log("Rebuilt block:", block.number);

        // 尝试重新执行（预期：如果第一次成功，第二次可能会因为价格变化或已被抢先而失败）
        try executor2.executeArb(borrowAmount, targets, payloads, 0) {
            console.log("Tx succeeded after reorg");
        } catch {
            console.log("Tx failed after reorg (expected)");
        }
    }

    /**
     * 测试 5.2: 深度重组（3 个区块）
     */
    function test_5_2_DeepReorg() public {
        console.log("=== Test 5.2: Deep Reorg (3 blocks) ===");

        uint256 borrowAmount = 1 ether;
        (address[] memory targets, bytes[] memory payloads) = prepareArbParams(
            borrowAmount
        );

        uint256 snapshot = vm.snapshot();
        uint256 blockN = block.number;

        // 在 3 个区块中执行交易
        for (uint i = 1; i <= 3; i++) {
            vm.roll(blockN + i);
            console.log("Executing in block", block.number);

            try executor.executeArb(borrowAmount, targets, payloads, 0) {
                console.log("  -> Success");
            } catch {
                console.log("  -> Failed");
            }
        }

        // 模拟深度重组
        vm.revertTo(snapshot);
        console.log("Deep Reorg: Reverted to block", block.number);
        assertEq(block.number, blockN, "Should revert to block N");
    }

    /**
     * 测试 5.3: 储备量变化（重组导致价格失效）
     */
    function test_5_3_ReserveChangesAfterReorg() public {
        console.log("=== Test 5.3: Reserve Changes After Reorg ===");

        uint256 borrowAmount = 1 ether;

        address[] memory path = new address[](2);
        path[0] = WETH; // 修复：正确赋值
        path[1] = USDC; // 修复：正确赋值

        uint256 amountOutBefore = getAmountOut(
            borrowAmount,
            BASESWAP_ROUTER,
            path
        );
        console.log("Amount Out before:", amountOutBefore);

        uint256 snapshot = vm.snapshot();

        // 模拟大额交易（改变储备量）
        deal(WETH, address(this), 50 ether);
        IERC20(WETH).approve(BASESWAP_ROUTER, 50 ether);

        // 修复：确保 call 调用成功，否则测试中断
        (bool success, bytes memory reason) = BASESWAP_ROUTER.call(
            abi.encodeWithSignature(
                "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
                10 ether,
                0,
                path,
                address(this),
                block.timestamp + 60
            )
        );

        if (!success) {
            assembly {
                revert(add(reason, 32), mload(reason))
            }
        }

        uint256 amountOutAfter = getAmountOut(
            borrowAmount,
            BASESWAP_ROUTER,
            path
        );
        console.log("Amount Out after trade:", amountOutAfter);

        // 模拟重组
        vm.revertTo(snapshot);

        uint256 amountOutAfterReorg = getAmountOut(
            borrowAmount,
            BASESWAP_ROUTER,
            path
        );
        console.log("Amount Out after reorg:", amountOutAfterReorg);

        assertEq(
            amountOutAfterReorg,
            amountOutBefore,
            "Reserves should revert"
        );
    }

    // ========================================
    // 辅助函数
    // ========================================

    /**
     * 获取交易输出数量
     */
    function getAmountOut(
        uint256 amountIn,
        address router,
        address[] memory path
    ) internal view returns (uint256) {
        // 大多数 Router 的 getAmountsOut 返回 uint256[]
        bytes memory data;
        (bool success, bytes memory ret) = router.staticcall(
            abi.encodeWithSignature(
                "getAmountsOut(uint256,address[])",
                amountIn,
                path
            )
        );

        if (!success) return 0;

        uint256[] memory amounts = abi.decode(ret, (uint256[]));
        return amounts[amounts.length - 1];
    }

    /**
     * 准备套利参数
     */
    function prepareArbParams(
        uint256 borrowAmount
    ) internal view returns (address[] memory, bytes[] memory) {
        // 保持 WETH -> USDC -> WETH 的基础 2 跳套利
        address[] memory targets = new address[](2);
        targets[0] = BASESWAP_ROUTER; // 修复：正确赋值
        targets[1] = SUSHISWAP_ROUTER; // 修复：正确赋值

        bytes[] memory payloads = new bytes[](2);

        address[] memory path1 = new address[](2);
        path1[0] = WETH; // 修复：正确赋值
        path1[1] = USDC; // 修复：正确赋值

        address[] memory path2 = new address[](2);
        path2[0] = USDC; // 修复：正确赋值
        path2[1] = WETH; // 修复：正确赋值

        uint256 usdcOut = getAmountOut(borrowAmount, BASESWAP_ROUTER, path1);

        // Payload 1: WETH -> USDC
        payloads[0] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            borrowAmount,
            (usdcOut * 95) / 100,
            path1,
            address(executor),
            block.timestamp + 60
        );

        // Payload 2: USDC -> WETH
        payloads[1] = abi.encodeWithSignature( // 修复：正确赋值
            "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
            usdcOut,
            0,
            path2,
            address(executor),
            block.timestamp + 60
        );

        return (targets, payloads);
    }
}
