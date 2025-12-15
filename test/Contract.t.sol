// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/Contract.sol";

contract FlashLoanExecutorTest is Test {
    FlashLoanExecutor public executor;

    // Base WETH 地址
    address constant WETH = 0x4200000000000000000000000000000000000006;
    // BaseSwap Router 地址
    address constant ROUTER = 0x2948acBbC8795267E62a1220683A48E718B52585;

    function setUp() public {
        // 1. 部署合约
        executor = new FlashLoanExecutor();
    }

    // 测试 1: 检查 Owner 是否设置正确
    function testOwnerIsDeployer() public {
        assertEq(executor.owner(), address(this));
    }

    // 测试 2: 检查授权功能 (这是 Bot 能否工作的关键)
    function testApprove() public {
        // 授权 Router 无限额度使用 WETH
        executor.approveToken(WETH, ROUTER, type(uint256).max);

        // 检查链上结果
        uint256 allowance = IERC20(WETH).allowance(address(executor), ROUTER);

        // 验证额度是否为最大值
        assertEq(allowance, type(uint256).max);
        console.log("Approval successful. Allowance:", allowance);
    }

    // 测试 3: 安全性检查 - 别人不能调用授权
    function testRevertWhenOthersApprove() public {
        // 1. 明确预期会抛出 OwnableUnauthorizedAccount 错误
        vm.expectRevert(
            abi.encodeWithSignature(
                "OwnableUnauthorizedAccount(address)",
                address(0x123)
            )
        );

        // 2. 模拟切换成另一个用户 (黑客)
        vm.prank(address(0x123));

        // 尝试调用授权
        executor.approveToken(WETH, ROUTER, 1000);
    }

    // 测试 4: 安全性检查 - 别人不能调用闪电贷
    function testRevertWhenOthersExecute() public {
        address[] memory targets = new address[](1);
        bytes[] memory payloads = new bytes[](1);

        // 1. 明确预期会抛出 OwnableUnauthorizedAccount 错误
        vm.expectRevert(
            abi.encodeWithSignature(
                "OwnableUnauthorizedAccount(address)",
                address(0x123)
            )
        );

        // 2. 模拟切换成另一个用户
        vm.prank(address(0x123));

        // 尝试触发闪电贷
        executor.executeArb(1 ether, targets, payloads, 0);
    }

    // 测试 5: 提款测试 (模拟 WETH 提款)
    function testWithdraw() public {
        // 给合约里“作弊”塞一点 WETH
        deal(WETH, address(executor), 10 ether);

        uint256 startBal = IERC20(WETH).balanceOf(address(this));

        // 提款
        executor.withdraw(WETH);

        uint256 endBal = IERC20(WETH).balanceOf(address(this));

        // 验证钱是否到了测试账户里
        assertEq(endBal - startBal, 10 ether);
    }

    // 测试 6: 提款测试 (模拟 ETH 提款)
    function testWithdrawETH() public {
        // 模拟一个简单的 EOA 钱包来接收 ETH
        address payable receiver = payable(address(1));

        // 给合约里塞一点 ETH
        vm.deal(address(executor), 5 ether);

        uint256 startReceiverBal = receiver.balance;

        // 提款给 receiver (先切换 Owner)
        vm.prank(address(this));
        executor.transferOwnership(receiver); // 转移 Owner 权限给 receiver (EOA)

        // 模拟 receiver 提款
        vm.prank(receiver);
        executor.withdraw(address(0)); // receiver 提款

        uint256 endReceiverBal = receiver.balance;

        // 验证钱是否到了 EOA 钱包里
        assertEq(endReceiverBal - startReceiverBal, 5 ether);
    }
}
