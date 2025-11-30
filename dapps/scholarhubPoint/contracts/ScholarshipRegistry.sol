// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface IRewardManager {
    enum ActionType {
        CREATE_POST,
        CREATE_COMMENT,
        RECEIVE_REACTION,
        PUBLISH_SCHOLARSHIP,
        SCHOLARSHIP_APPROVED
    }

    function grantReward(address user, ActionType actionType) external;
}

/**
 * @title ScholarshipRegistry
 * @dev Manages scholarship publication and verification on-chain
 */
contract ScholarshipRegistry is Ownable, ReentrancyGuard {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    IRewardManager public rewardManager;

    enum ScholarshipStatus {
        PENDING,
        APPROVED,
        REJECTED
    }

    struct Scholarship {
        uint256 id;
        address publisher;
        string ipfsHash;
        string title;
        uint256 publishedAt;
        ScholarshipStatus status;
    }

    mapping(uint256 => Scholarship) public scholarships;
    uint256 public scholarshipCount;

    // Publisher statistics
    mapping(address => uint256) public publisherScholarshipCount;
    mapping(address => uint256) public publisherApprovedCount;

    // ============================================================================
    // EVENTS
    // ============================================================================

    event ScholarshipPublished(
        uint256 indexed id,
        address indexed publisher,
        string ipfsHash,
        string title
    );
    event ScholarshipApproved(uint256 indexed id);
    event ScholarshipRejected(uint256 indexed id);
    event RewardManagerUpdated(address indexed newRewardManager);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    constructor(address _rewardManager) Ownable(msg.sender) {
        require(_rewardManager != address(0), "SR: Invalid reward manager");
        rewardManager = IRewardManager(_rewardManager);
    }

    // ============================================================================
    // SCHOLARSHIP PUBLICATION
    // ============================================================================

    /**
     * @notice Publishes a new scholarship on-chain
     * @param ipfsHash IPFS hash containing full scholarship data
     * @param title Scholarship title for quick display
     * @return Scholarship ID
     */
    function publishScholarship(
        string memory ipfsHash,
        string memory title
    ) external nonReentrant returns (uint256) {
        require(bytes(ipfsHash).length > 0, "SR: Empty IPFS hash");
        require(bytes(title).length > 0, "SR: Empty title");

        scholarshipCount++;
        uint256 newId = scholarshipCount;

        scholarships[newId] = Scholarship({
            id: newId,
            publisher: msg.sender,
            ipfsHash: ipfsHash,
            title: title,
            publishedAt: block.timestamp,
            status: ScholarshipStatus.PENDING
        });

        publisherScholarshipCount[msg.sender]++;

        // Auto-reward for publishing
        rewardManager.grantReward(
            msg.sender,
            IRewardManager.ActionType.PUBLISH_SCHOLARSHIP
        );

        emit ScholarshipPublished(newId, msg.sender, ipfsHash, title);
        return newId;
    }

    // ============================================================================
    // ADMIN FUNCTIONS
    // ============================================================================

    /**
     * @notice Approves a pending scholarship
     * @param scholarshipId ID to approve
     */
    function approveScholarship(uint256 scholarshipId) external onlyOwner {
        Scholarship storage scholarship = scholarships[scholarshipId];
        require(scholarship.id != 0, "SR: Scholarship does not exist");
        require(
            scholarship.status == ScholarshipStatus.PENDING,
            "SR: Not pending"
        );

        scholarship.status = ScholarshipStatus.APPROVED;
        publisherApprovedCount[scholarship.publisher]++;

        // Bonus reward for approval
        rewardManager.grantReward(
            scholarship.publisher,
            IRewardManager.ActionType.SCHOLARSHIP_APPROVED
        );

        emit ScholarshipApproved(scholarshipId);
    }

    /**
     * @notice Rejects a pending scholarship
     * @param scholarshipId ID to reject
     */
    function rejectScholarship(uint256 scholarshipId) external onlyOwner {
        Scholarship storage scholarship = scholarships[scholarshipId];
        require(scholarship.id != 0, "SR: Scholarship does not exist");
        require(
            scholarship.status == ScholarshipStatus.PENDING,
            "SR: Not pending"
        );

        scholarship.status = ScholarshipStatus.REJECTED;
        emit ScholarshipRejected(scholarshipId);
    }

    /**
     * @notice Batch approves multiple scholarships
     * @param scholarshipIds Array of IDs to approve
     */
    function batchApproveScholarships(
        uint256[] calldata scholarshipIds
    ) external onlyOwner {
        require(scholarshipIds.length <= 100, "SR: Batch too large");

        for (uint256 i = 0; i < scholarshipIds.length; i++) {
            uint256 id = scholarshipIds[i];
            Scholarship storage scholarship = scholarships[id];

            if (
                scholarship.id == 0 ||
                scholarship.status != ScholarshipStatus.PENDING
            ) {
                continue;
            }

            scholarship.status = ScholarshipStatus.APPROVED;
            publisherApprovedCount[scholarship.publisher]++;

            rewardManager.grantReward(
                scholarship.publisher,
                IRewardManager.ActionType.SCHOLARSHIP_APPROVED
            );

            emit ScholarshipApproved(id);
        }
    }

    /**
     * @notice Updates the RewardManager contract address
     * @param _newRewardManager New RewardManager address
     */
    function setRewardManager(address _newRewardManager) external onlyOwner {
        require(_newRewardManager != address(0), "SR: Invalid address");
        rewardManager = IRewardManager(_newRewardManager);
        emit RewardManagerUpdated(_newRewardManager);
    }

    // ============================================================================
    // VIEW FUNCTIONS
    // ============================================================================

    /**
     * @notice Gets scholarship details
     * @param scholarshipId ID to query
     * @return Scholarship struct
     */
    function getScholarship(
        uint256 scholarshipId
    ) external view returns (Scholarship memory) {
        require(scholarships[scholarshipId].id != 0, "SR: Does not exist");
        return scholarships[scholarshipId];
    }

    /**
     * @notice Gets publisher statistics
     * @param publisher Address to query
     * @return totalPublished Total scholarships published
     * @return totalApproved Total scholarships approved
     */
    function getPublisherStats(
        address publisher
    ) external view returns (uint256 totalPublished, uint256 totalApproved) {
        return (
            publisherScholarshipCount[publisher],
            publisherApprovedCount[publisher]
        );
    }

    /**
     * @notice Gets scholarships by status
     * @param status Status to filter
     * @param limit Maximum results
     * @return Array of scholarship IDs
     */
    function getScholarshipsByStatus(
        ScholarshipStatus status,
        uint256 limit
    ) external view returns (uint256[] memory) {
        uint256 count = 0;
        for (uint256 i = 1; i <= scholarshipCount; i++) {
            if (scholarships[i].status == status) {
                count++;
                if (count >= limit) break;
            }
        }

        uint256 resultSize = count > limit ? limit : count;
        uint256[] memory result = new uint256[](resultSize);

        uint256 resultIndex = 0;
        for (
            uint256 i = 1;
            i <= scholarshipCount && resultIndex < resultSize;
            i++
        ) {
            if (scholarships[i].status == status) {
                result[resultIndex] = i;
                resultIndex++;
            }
        }

        return result;
    }

    /**
     * @notice Gets scholarships published by a user
     * @param publisher Publisher address
     * @param limit Maximum results
     * @return Array of scholarship IDs
     */
    function getScholarshipsByPublisher(
        address publisher,
        uint256 limit
    ) external view returns (uint256[] memory) {
        uint256 count = 0;
        for (uint256 i = 1; i <= scholarshipCount; i++) {
            if (scholarships[i].publisher == publisher) {
                count++;
                if (count >= limit) break;
            }
        }

        uint256 resultSize = count > limit ? limit : count;
        uint256[] memory result = new uint256[](resultSize);

        uint256 resultIndex = 0;
        for (
            uint256 i = scholarshipCount;
            i >= 1 && resultIndex < resultSize;
            i--
        ) {
            if (scholarships[i].publisher == publisher) {
                result[resultIndex] = i;
                resultIndex++;
            }
        }

        return result;
    }

    /**
     * @notice Checks if scholarship exists
     * @param scholarshipId ID to check
     * @return True if exists
     */
    function scholarshipExists(
        uint256 scholarshipId
    ) external view returns (bool) {
        return scholarships[scholarshipId].id != 0;
    }

    /**
     * @notice Gets scholarship status
     * @param scholarshipId ID to check
     * @return Status enum
     */
    function getScholarshipStatus(
        uint256 scholarshipId
    ) external view returns (ScholarshipStatus) {
        require(scholarships[scholarshipId].id != 0, "SR: Does not exist");
        return scholarships[scholarshipId].status;
    }
}
