// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {BugBountyPlatform} from "../src/BugBountyPlatform.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract BugBountyPlatformTest is Test {
    BugBountyPlatform internal platform;
    MockUSDC internal usdc;

    address internal owner = address(0xA11CE);
    address internal researcher = address(0xB0B);
    address internal treasury = address(0xCAFE);

    uint256 internal constant REWARD = 1_000e6;
    uint256 internal constant STAKE = 1 ether;

    function setUp() public {
        vm.deal(researcher, 10 ether);

        vm.startPrank(owner);
        usdc = new MockUSDC();
        platform = new BugBountyPlatform(treasury);
        vm.stopPrank();
    }

    function testCreateBounty() public {
        vm.prank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD, STAKE);

        (
            address bountyOwner,
            IERC20 rewardToken,
            uint256 rewardAmount,
            uint256 baseStake,
            bool funded,
            bool active
        ) = platform.bounties(bountyId);

        assertEq(bountyOwner, owner);
        assertEq(address(rewardToken), address(usdc));
        assertEq(rewardAmount, REWARD);
        assertEq(baseStake, STAKE);
        assertEq(funded, false);
        assertEq(active, true);
    }

    function testFundBounty() public {
        vm.startPrank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD, STAKE);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(platform)), REWARD);
    }

    function testSubmitAndAcceptReport() public {
        vm.startPrank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD, STAKE);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();

        bytes32 commitHash = keccak256("report-1");
        bytes32 cidDigest = keccak256("cid-1");
        bytes32 hSteps = keccak256("steps");
        bytes32 hImpact = keccak256("impact");
        bytes32 hPoc = keccak256("poc");

        uint256 researcherBalanceBefore = researcher.balance;

        vm.prank(researcher);
        uint256 submissionId = platform.submitReport{value: STAKE}(
            bountyId,
            commitHash,
            cidDigest,
            hSteps,
            hImpact,
            hPoc
        );

        assertEq(platform.getSubmissionCount(bountyId), 1);
        assertEq(researcher.balance, researcherBalanceBefore - STAKE);

        vm.prank(owner);
        platform.acceptReport(bountyId, submissionId);

        assertEq(usdc.balanceOf(researcher), REWARD);
        assertEq(researcher.balance, researcherBalanceBefore);
    }

    function testRevertIfStakeTooLow() public {
        vm.startPrank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD, STAKE);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();

        vm.prank(researcher);
        vm.expectRevert(BugBountyPlatform.InsufficientStake.selector);
        platform.submitReport{value: 0.5 ether}(
            bountyId,
            keccak256("report-1"),
            keccak256("cid-1"),
            keccak256("steps"),
            keccak256("impact"),
            keccak256("poc")
        );
    }

    function testRejectReportSlashesStake() public {
        vm.startPrank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD, STAKE);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();

        vm.prank(researcher);
        uint256 submissionId = platform.submitReport{value: STAKE}(
            bountyId,
            keccak256("report-1"),
            keccak256("cid-1"),
            keccak256("steps"),
            keccak256("impact"),
            keccak256("poc")
        );

        uint256 treasuryBalanceBefore = treasury.balance;

        vm.prank(owner);
        platform.rejectReport(bountyId, submissionId);

        assertEq(treasury.balance, treasuryBalanceBefore + STAKE);
    }
}
