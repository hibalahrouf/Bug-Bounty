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

    address internal committee1 = address(0x101);
    address internal committee2 = address(0x102);
    address internal committee3 = address(0x103);

    uint256 internal constant REWARD = 1_000e6;
    uint256 internal constant STAKE = 1 ether;
    uint256 internal constant THRESHOLD = 2;

    function setUp() public {
        vm.deal(researcher, 10 ether);

        vm.startPrank(owner);
        usdc = new MockUSDC();
        platform = new BugBountyPlatform(treasury);
        vm.stopPrank();
    }

    function _committee() internal view returns (address[] memory members) {
        members = new address[](3);
        members[0] = committee1;
        members[1] = committee2;
        members[2] = committee3;
    }

    function _createAndFundBounty() internal returns (uint256 bountyId) {
        vm.startPrank(owner);
        bountyId = platform.createBounty(address(usdc), REWARD, STAKE, _committee(), THRESHOLD);
        usdc.approve(address(platform), REWARD);
        platform.fundBounty(bountyId);
        vm.stopPrank();
    }

    function _submitDefaultReport(uint256 bountyId) internal returns (uint256 submissionId) {
        vm.prank(researcher);
        submissionId = platform.submitReport{value: STAKE}(
            bountyId,
            keccak256("report-1"),
            keccak256("cid-1"),
            keccak256("steps"),
            keccak256("impact"),
            keccak256("poc")
        );
    }

    function testCreateBounty() public {
        vm.prank(owner);
        uint256 bountyId = platform.createBounty(address(usdc), REWARD, STAKE, _committee(), THRESHOLD);

        (
            address bountyOwner,
            IERC20 rewardToken,
            uint256 rewardAmount,
            uint256 baseStake,
            bool funded,
            bool active,
            uint256 voteThreshold
        ) = platform.bounties(bountyId);

        assertEq(bountyOwner, owner);
        assertEq(address(rewardToken), address(usdc));
        assertEq(rewardAmount, REWARD);
        assertEq(baseStake, STAKE);
        assertEq(funded, false);
        assertEq(active, true);
        assertEq(voteThreshold, THRESHOLD);

        address[] memory members = platform.getCommittee(bountyId);
        assertEq(members.length, 3);
        assertEq(members[0], committee1);
        assertEq(members[1], committee2);
        assertEq(members[2], committee3);
    }

    function testFundBounty() public {
        uint256 bountyId = _createAndFundBounty();
        assertEq(usdc.balanceOf(address(platform)), REWARD);

        (,,,, bool funded,,) = platform.bounties(bountyId);
        assertEq(funded, true);
    }

    function testRevertIfStakeTooLow() public {
        uint256 bountyId = _createAndFundBounty();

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

    function testCommitteeAcceptFlow() public {
        uint256 bountyId = _createAndFundBounty();

        uint256 researcherBalanceBefore = researcher.balance; // capture before stake is spent

        uint256 submissionId = _submitDefaultReport(bountyId);

        vm.prank(committee1);
        platform.voteAccept(bountyId, submissionId);

        assertEq(usdc.balanceOf(researcher), 0);
        assertEq(researcher.balance, researcherBalanceBefore - STAKE); // stake spent, not yet refunded

        vm.prank(committee2);
        platform.voteAccept(bountyId, submissionId);

        assertEq(usdc.balanceOf(researcher), REWARD);
        assertEq(researcher.balance, researcherBalanceBefore);

        (,,,,,,,,,BugBountyPlatform.SubmissionStatus acceptStatus) = platform.submissions(bountyId, submissionId);
        assertEq(
            uint8(acceptStatus),
            uint8(BugBountyPlatform.SubmissionStatus.Accepted)
        );
    }

    function testCommitteeRejectFlow() public {
        uint256 bountyId = _createAndFundBounty();
        uint256 submissionId = _submitDefaultReport(bountyId);

        uint256 treasuryBalanceBefore = treasury.balance;

        vm.prank(committee1);
        platform.voteReject(bountyId, submissionId);

        vm.prank(committee2);
        platform.voteReject(bountyId, submissionId);

        assertEq(treasury.balance, treasuryBalanceBefore + STAKE);

        (,,,,,,,,,BugBountyPlatform.SubmissionStatus rejectStatus) = platform.submissions(bountyId, submissionId);
        assertEq(
            uint8(rejectStatus),
            uint8(BugBountyPlatform.SubmissionStatus.Rejected)
        );
    }

    function testRevertIfNonCommitteeVotes() public {
        uint256 bountyId = _createAndFundBounty();
        uint256 submissionId = _submitDefaultReport(bountyId);

        vm.prank(researcher);
        vm.expectRevert(BugBountyPlatform.NotCommitteeMember.selector);
        platform.voteAccept(bountyId, submissionId);
    }

    function testRevertIfCommitteeVotesTwice() public {
        uint256 bountyId = _createAndFundBounty();
        uint256 submissionId = _submitDefaultReport(bountyId);

        vm.prank(committee1);
        platform.voteAccept(bountyId, submissionId);

        vm.prank(committee1);
        vm.expectRevert(BugBountyPlatform.AlreadyVoted.selector);
        platform.voteAccept(bountyId, submissionId);
    }
}
