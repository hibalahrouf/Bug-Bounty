// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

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
        uint256 baseStake;
        bool funded;
        bool active;
    }

    struct Submission {
        address reporter;
        bytes32 commitHash;
        bytes32 cidDigest;
        bytes32 hSteps;
        bytes32 hImpact;
        bytes32 hPoc;
        uint256 stakeAmount;
        SubmissionStatus status;
    }

    address public treasury;
    uint256 public bountyCount;

    mapping(uint256 => Bounty) public bounties;
    mapping(uint256 => Submission[]) public submissions;

    event BountyCreated(
        uint256 indexed bountyId,
        address indexed owner,
        address indexed rewardToken,
        uint256 rewardAmount,
        uint256 baseStake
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
        uint256 rewardAmount,
        uint256 refundedStake
    );

    event ReportRejected(
        uint256 indexed bountyId,
        uint256 indexed submissionId,
        address indexed reporter,
        uint256 slashedStake
    );

    error InvalidRewardAmount();
    error InvalidToken();
    error InvalidStakeAmount();
    error InvalidTreasury();
    error NotBountyOwner();
    error BountyAlreadyFunded();
    error BountyNotFunded();
    error BountyNotActive();
    error InvalidSubmission();
    error InsufficientStake();

    constructor(address _treasury) {
        if (_treasury == address(0)) revert InvalidTreasury();
        treasury = _treasury;
    }

    function createBounty(
        address rewardToken,
        uint256 rewardAmount,
        uint256 baseStake
    ) external returns (uint256 bountyId) {
        if (rewardToken == address(0)) revert InvalidToken();
        if (rewardAmount == 0) revert InvalidRewardAmount();
        if (baseStake == 0) revert InvalidStakeAmount();

        bountyId = ++bountyCount;

        bounties[bountyId] = Bounty({
            owner: msg.sender,
            rewardToken: IERC20(rewardToken),
            rewardAmount: rewardAmount,
            baseStake: baseStake,
            funded: false,
            active: true
        });

        emit BountyCreated(bountyId, msg.sender, rewardToken, rewardAmount, baseStake);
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

    function submitReport(
        uint256 bountyId,
        bytes32 commitHash,
        bytes32 cidDigest,
        bytes32 hSteps,
        bytes32 hImpact,
        bytes32 hPoc
    ) external payable returns (uint256 submissionId) {
        Bounty storage bounty = bounties[bountyId];

        if (!bounty.active) revert BountyNotActive();
        if (!bounty.funded) revert BountyNotFunded();
        if (msg.value < bounty.baseStake) revert InsufficientStake();

        submissions[bountyId].push(
            Submission({
                reporter: msg.sender,
                commitHash: commitHash,
                cidDigest: cidDigest,
                hSteps: hSteps,
                hImpact: hImpact,
                hPoc: hPoc,
                stakeAmount: msg.value,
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

        (bool ok, ) = payable(report.reporter).call{value: report.stakeAmount}("");
        require(ok, "Stake refund failed");

        emit ReportAccepted(
            bountyId,
            submissionId,
            report.reporter,
            bounty.rewardAmount,
            report.stakeAmount
        );
    }

    function rejectReport(uint256 bountyId, uint256 submissionId) external nonReentrant {
        Bounty storage bounty = bounties[bountyId];

        if (msg.sender != bounty.owner) revert NotBountyOwner();
        if (!bounty.funded) revert BountyNotFunded();
        if (submissionId >= submissions[bountyId].length) revert InvalidSubmission();

        Submission storage report = submissions[bountyId][submissionId];
        if (report.status != SubmissionStatus.Submitted) revert InvalidSubmission();

        report.status = SubmissionStatus.Rejected;

        (bool ok, ) = payable(treasury).call{value: report.stakeAmount}("");
        require(ok, "Stake transfer failed");

        emit ReportRejected(
            bountyId,
            submissionId,
            report.reporter,
            report.stakeAmount
        );
    }

    function getSubmissionCount(uint256 bountyId) external view returns (uint256) {
        return submissions[bountyId].length;
    }
}
