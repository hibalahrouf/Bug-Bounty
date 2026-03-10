// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/BugBountyPlatform.sol";
import "../src/MockUSDC.sol";

contract BugBountyPlatformTest is Test {
    BugBountyPlatform internal platform;
    MockUSDC internal usdc;

    address internal owner = address(0xA11CE);
    address internal researcher = address(0xB0B);

    uint256 internal constant REWARD = 1_000e6;

    function setUp() public {
        vm.startPrank(owner);
        usdc = new MockUSDC();
        platform = new BugBountyPlatform();
        usdc.transfer(owner, REWARD);
        vm.stopPrank();
    }

    function testCreateBounty() public {
        vm.prank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD);

        (
            address bountyOwner,
            IERC20 rewardToken,
            uint256 rewardAmount,
            bool funded,
            bool active
        ) = platform.bounties(bountyId);

        assertEq(bountyOwner, owner);
        assertEq(address(rewardToken), address(usdc));
        assertEq(rewardAmount, REWARD);
        assertEq(funded, false);
        assertEq(active, true);
    }

    function testFundBounty() public {
        vm.startPrank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(platform)), REWARD);
    }

    function testSubmitAndAcceptReport() public {
        vm.startPrank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();

        bytes32 commitHash = keccak256("report-1");

        vm.prank(researcher);
        uint256 submissionId = platform.submitReport(bountyId, commitHash);

        assertEq(platform.getSubmissionCount(bountyId), 1);

        vm.prank(owner);
        platform.acceptReport(bountyId, submissionId);

        assertEq(usdc.balanceOf(researcher), REWARD);
    }
}
