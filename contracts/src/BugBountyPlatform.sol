// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract BugBountyPlatform is ReentrancyGuard {
    using SafeERC20 for IERC20;

    enum SubmissionStatus {
        Submitted,
        Accepted,
        Rejected
    }

    struct Bounty {
        address owner;
        IERC20 rewardToken;
        uint256 rewardAmount;
        bool funded;
        bool active;
    }

    struct Submission {
        address reporter;
        bytes32 commitHash;
        SubmissionStatus status;
    }

    uint256 public bountyCount;

    mapping(uint256 => Bounty) public bounties;
    mapping(uint256 => Submission[]) public submissions;

    event BountyCreated(
        uint256 indexed bountyId,
        address indexed owner,
        address indexed rewardToken,
        uint256 rewardAmount
    );

    event BountyFunded(uint256 indexed bountyId, uint256 amount);

    event ReportSubmitted(
        uint256 indexed bountyId,
        uint256 indexed submissionId,
        address indexed reporter,
        bytes32 commitHash
    );

    event ReportAccepted(
        uint256 indexed bountyId,
        uint256 indexed submissionId,
        address indexed reporter,
        uint256 rewardAmount
    );

    error InvalidRewardAmount();
    error InvalidToken();
    error NotBountyOwner();
    error BountyAlreadyFunded();
    error BountyNotFunded();
    error BountyNotActive();
    error InvalidSubmission();

    function createBounty(address rewardToken, uint256 rewardAmount) external returns (uint256 bountyId) {
        if (rewardToken == address(0)) revert InvalidToken();
        if (rewardAmount == 0) revert InvalidRewardAmount();

        bountyId = ++bountyCount;

        bounties[bountyId] = Bounty({
            owner: msg.sender,
            rewardToken: IERC20(rewardToken),
            rewardAmount: rewardAmount,
            funded: false,
            active: true
        });

        emit BountyCreated(bountyId, msg.sender, rewardToken, rewardAmount);
    }

    function fundBounty(uint256 bountyId) external {
        Bounty storage bounty = bounties[bountyId];

        if (msg.sender != bounty.owner) revert NotBountyOwner();
        if (address(bounty.rewardToken) == address(0)) revert InvalidToken();
        if (bounty.funded) revert BountyAlreadyFunded();

        bounty.rewardToken.safeTransferFrom(msg.sender, address(this), bounty.rewardAmount);
        bounty.funded = true;

        emit BountyFunded(bountyId, bounty.rewardAmount);
    }

    function submitReport(uint256 bountyId, bytes32 commitHash) external returns (uint256 submissionId) {
        Bounty storage bounty = bounties[bountyId];

        if (!bounty.active) revert BountyNotActive();
        if (!bounty.funded) revert BountyNotFunded();

        submissions[bountyId].push(
            Submission({
                reporter: msg.sender,
                commitHash: commitHash,
                status: SubmissionStatus.Submitted
            })
        );

        submissionId = submissions[bountyId].length - 1;

        emit ReportSubmitted(bountyId, submissionId, msg.sender, commitHash);
    }

    function acceptReport(uint256 bountyId, uint256 submissionId) external nonReentrant {
        Bounty storage bounty = bounties[bountyId];

        if (msg.sender != bounty.owner) revert NotBountyOwner();
        if (!bounty.funded) revert BountyNotFunded();
        if (submissionId >= submissions[bountyId].length) revert InvalidSubmission();

        Submission storage report = submissions[bountyId][submissionId];
        if (report.status != SubmissionStatus.Submitted) revert InvalidSubmission();

        report.status = SubmissionStatus.Accepted;
        bounty.rewardToken.safeTransfer(report.reporter, bounty.rewardAmount);

        emit ReportAccepted(bountyId, submissionId, report.reporter, bounty.rewardAmount);
    }

    function getSubmissionCount(uint256 bountyId) external view returns (uint256) {
        return submissions[bountyId].length;
    }
}
