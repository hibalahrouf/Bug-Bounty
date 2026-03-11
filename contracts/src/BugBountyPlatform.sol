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
        address[] committee;
        uint256 voteThreshold;
    }

    struct Submission {
        address reporter;
        bytes32 commitHash;
        bytes32 cidDigest;
        bytes32 hSteps;
        bytes32 hImpact;
        bytes32 hPoc;
        uint256 stakeAmount;
        uint256 acceptVotes;
        uint256 rejectVotes;
        SubmissionStatus status;
    }

    address public treasury;
    uint256 public bountyCount;

    mapping(uint256 => Bounty) public bounties;
    mapping(uint256 => Submission[]) public submissions;
    mapping(uint256 => mapping(uint256 => mapping(address => bool))) public hasVoted;

    event BountyCreated(
        uint256 indexed bountyId,
        address indexed owner,
        address indexed rewardToken,
        uint256 rewardAmount,
        uint256 baseStake,
        uint256 committeeSize,
        uint256 voteThreshold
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

    event VotedAccept(
        uint256 indexed bountyId,
        uint256 indexed submissionId,
        address indexed voter,
        uint256 acceptVotes
    );

    event VotedReject(
        uint256 indexed bountyId,
        uint256 indexed submissionId,
        address indexed voter,
        uint256 rejectVotes
    );

    error InvalidRewardAmount();
    error InvalidToken();
    error InvalidStakeAmount();
    error InvalidTreasury();
    error InvalidThreshold();
    error EmptyCommittee();
    error ZeroCommitteeMember();
    error DuplicateCommitteeMember();
    error NotBountyOwner();
    error BountyAlreadyFunded();
    error BountyNotFunded();
    error BountyNotActive();
    error InvalidSubmission();
    error InsufficientStake();
    error NotCommitteeMember();
    error AlreadyVoted();

    constructor(address _treasury) {
        if (_treasury == address(0)) revert InvalidTreasury();
        treasury = _treasury;
    }

    function createBounty(
        address rewardToken,
        uint256 rewardAmount,
        uint256 baseStake,
        address[] calldata committee,
        uint256 threshold
    ) external returns (uint256 bountyId) {
        if (rewardToken == address(0)) revert InvalidToken();
        if (rewardAmount == 0) revert InvalidRewardAmount();
        if (baseStake == 0) revert InvalidStakeAmount();
        if (committee.length == 0) revert EmptyCommittee();
        if (threshold == 0 || threshold > committee.length) revert InvalidThreshold();

        _validateCommittee(committee);

        bountyId = ++bountyCount;

        Bounty storage bounty = bounties[bountyId];
        bounty.owner = msg.sender;
        bounty.rewardToken = IERC20(rewardToken);
        bounty.rewardAmount = rewardAmount;
        bounty.baseStake = baseStake;
        bounty.funded = false;
        bounty.active = true;
        bounty.voteThreshold = threshold;

        for (uint256 i = 0; i < committee.length; i++) {
            bounty.committee.push(committee[i]);
        }

        emit BountyCreated(
            bountyId,
            msg.sender,
            rewardToken,
            rewardAmount,
            baseStake,
            committee.length,
            threshold
        );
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
                acceptVotes: 0,
                rejectVotes: 0,
                status: SubmissionStatus.Submitted
            })
        );

        submissionId = submissions[bountyId].length - 1;

        emit ReportSubmitted(bountyId, submissionId, msg.sender, commitHash);
    }

    function voteAccept(uint256 bountyId, uint256 submissionId) external nonReentrant {
        if (!isCommitteeMember(bountyId, msg.sender)) revert NotCommitteeMember();
        if (submissionId >= submissions[bountyId].length) revert InvalidSubmission();
        if (hasVoted[bountyId][submissionId][msg.sender]) revert AlreadyVoted();

        Submission storage report = submissions[bountyId][submissionId];
        if (report.status != SubmissionStatus.Submitted) revert InvalidSubmission();

        hasVoted[bountyId][submissionId][msg.sender] = true;
        report.acceptVotes++;

        emit VotedAccept(bountyId, submissionId, msg.sender, report.acceptVotes);

        if (report.acceptVotes >= bounties[bountyId].voteThreshold) {
            _finalizeAccept(bountyId, submissionId);
        }
    }

    function voteReject(uint256 bountyId, uint256 submissionId) external nonReentrant {
        if (!isCommitteeMember(bountyId, msg.sender)) revert NotCommitteeMember();
        if (submissionId >= submissions[bountyId].length) revert InvalidSubmission();
        if (hasVoted[bountyId][submissionId][msg.sender]) revert AlreadyVoted();

        Submission storage report = submissions[bountyId][submissionId];
        if (report.status != SubmissionStatus.Submitted) revert InvalidSubmission();

        hasVoted[bountyId][submissionId][msg.sender] = true;
        report.rejectVotes++;

        emit VotedReject(bountyId, submissionId, msg.sender, report.rejectVotes);

        if (report.rejectVotes >= bounties[bountyId].voteThreshold) {
            _finalizeReject(bountyId, submissionId);
        }
    }

    function isCommitteeMember(uint256 bountyId, address user) public view returns (bool) {
        address[] storage members = bounties[bountyId].committee;

        for (uint256 i = 0; i < members.length; i++) {
            if (members[i] == user) return true;
        }

        return false;
    }

    function getCommittee(uint256 bountyId) external view returns (address[] memory) {
        return bounties[bountyId].committee;
    }

    function getSubmissionCount(uint256 bountyId) external view returns (uint256) {
        return submissions[bountyId].length;
    }

    function _finalizeAccept(uint256 bountyId, uint256 submissionId) internal {
        Bounty storage bounty = bounties[bountyId];
        Submission storage report = submissions[bountyId][submissionId];

        if (!bounty.funded) revert BountyNotFunded();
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

    function _finalizeReject(uint256 bountyId, uint256 submissionId) internal {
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

    function _validateCommittee(address[] calldata committee) internal pure {
        for (uint256 i = 0; i < committee.length; i++) {
            if (committee[i] == address(0)) revert ZeroCommitteeMember();

            for (uint256 j = i + 1; j < committee.length; j++) {
                if (committee[i] == committee[j]) revert DuplicateCommitteeMember();
            }
        }
    }
}
