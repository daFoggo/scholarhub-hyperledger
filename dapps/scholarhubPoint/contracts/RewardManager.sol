// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface IScholarPoint {
    function mint(address to, uint256 amount) external;
    function balanceOf(address account) external view returns (uint256);
}

/**
 * @title RewardManager
 * @dev Controls SPT token distribution for ScholarHub platform activities
 */
contract RewardManager is Ownable, ReentrancyGuard {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    IScholarPoint public sptToken;
    mapping(address => bool) public operators;

    /**
     * @notice Platform actions that earn SPT rewards
     */
    enum ActionType {
        CREATE_POST,            // Publishing post
        CREATE_COMMENT,         // Writing comment
        RECEIVE_REACTION,       // Receiving like/reaction
        PUBLISH_SCHOLARSHIP,    // Publishing scholarship info
        SCHOLARSHIP_APPROVED    // Scholarship approved by admin
    }

    mapping(ActionType => uint256) public rewardAmounts;
    mapping(address => uint256) public totalRewardsClaimed;
    mapping(ActionType => uint256) public actionCooldowns;
    mapping(address => mapping(ActionType => uint256)) public lastActionTime;
    mapping(ActionType => uint256) public dailyLimits;
    mapping(address => mapping(ActionType => mapping(uint256 => uint256))) public dailyRewardsClaimed;

    // ============================================================================
    // EVENTS
    // ============================================================================

    event OperatorAdded(address indexed operator);
    event OperatorRemoved(address indexed operator);
    event RewardClaimed(address indexed user, ActionType actionType, uint256 amount);
    event RewardAmountUpdated(ActionType actionType, uint256 newAmount);
    event CooldownUpdated(ActionType actionType, uint256 newCooldown);
    event DailyLimitUpdated(ActionType actionType, uint256 newLimit);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    constructor(address _sptToken) Ownable(msg.sender) {
        require(_sptToken != address(0), "RM: Invalid token address");
        sptToken = IScholarPoint(_sptToken);

        // Community rewards
        rewardAmounts[ActionType.CREATE_POST] = 10 ether;
        rewardAmounts[ActionType.CREATE_COMMENT] = 2 ether;
        rewardAmounts[ActionType.RECEIVE_REACTION] = 1 ether;
        
        // Scholarship rewards
        rewardAmounts[ActionType.PUBLISH_SCHOLARSHIP] = 50 ether;
        rewardAmounts[ActionType.SCHOLARSHIP_APPROVED] = 100 ether;

        // Anti-spam limits
        dailyLimits[ActionType.RECEIVE_REACTION] = 50 ether;  // Max 50 reactions/day
        dailyLimits[ActionType.CREATE_COMMENT] = 20 ether;    // Max 10 comments/day
    }

    // ============================================================================
    // OPERATOR MANAGEMENT
    // ============================================================================

    function addOperator(address _operator) external onlyOwner {
        require(_operator != address(0), "RM: Invalid operator");
        require(!operators[_operator], "RM: Already operator");
        operators[_operator] = true;
        emit OperatorAdded(_operator);
    }

    function removeOperator(address _operator) external onlyOwner {
        require(operators[_operator], "RM: Not an operator");
        operators[_operator] = false;
        emit OperatorRemoved(_operator);
    }

    // ============================================================================
    // REWARD DISTRIBUTION
    // ============================================================================

    /**
     * @notice Awards SPT tokens for completed user action
     * @param user Recipient of the reward
     * @param actionType Type of action completed
     */
    function grantReward(address user, ActionType actionType) external nonReentrant {
        require(operators[msg.sender], "RM: Caller not authorized");
        require(user != address(0), "RM: Invalid user address");

        uint256 rewardAmount = rewardAmounts[actionType];
        require(rewardAmount > 0, "RM: Reward not configured");

        // Enforce cooldown if configured
        uint256 cooldown = actionCooldowns[actionType];
        if (cooldown > 0) {
            require(
                block.timestamp >= lastActionTime[user][actionType] + cooldown,
                "RM: Action in cooldown"
            );
        }

        // Enforce daily limit if configured
        uint256 dailyLimit = dailyLimits[actionType];
        if (dailyLimit > 0) {
            uint256 today = block.timestamp / 1 days;
            uint256 claimedToday = dailyRewardsClaimed[user][actionType][today];

            require(
                claimedToday + rewardAmount <= dailyLimit,
                "RM: Daily limit reached"
            );

            dailyRewardsClaimed[user][actionType][today] = claimedToday + rewardAmount;
        }

        // Update user statistics
        lastActionTime[user][actionType] = block.timestamp;
        totalRewardsClaimed[user] += rewardAmount;

        // Mint reward tokens
        sptToken.mint(user, rewardAmount);

        emit RewardClaimed(user, actionType, rewardAmount);
    }

    /**
     * @notice Processes multiple reward grants in a single transaction
     * @param users Array of recipient addresses
     * @param actionTypes Array of corresponding action types
     */
    function grantBatchRewards(
        address[] calldata users,
        ActionType[] calldata actionTypes
    ) external nonReentrant {
        require(operators[msg.sender], "RM: Caller not authorized");
        require(users.length == actionTypes.length, "RM: Array length mismatch");
        require(users.length <= 100, "RM: Batch too large");

        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];
            ActionType actionType = actionTypes[i];

            if (user == address(0)) continue;

            uint256 rewardAmount = rewardAmounts[actionType];
            if (rewardAmount == 0) continue;

            // Check cooldown
            uint256 cooldown = actionCooldowns[actionType];
            if (cooldown > 0 && block.timestamp < lastActionTime[user][actionType] + cooldown) {
                continue;
            }

            // Check daily limit
            uint256 dailyLimit = dailyLimits[actionType];
            if (dailyLimit > 0) {
                uint256 today = block.timestamp / 1 days;
                uint256 claimedToday = dailyRewardsClaimed[user][actionType][today];

                if (claimedToday + rewardAmount > dailyLimit) continue;

                dailyRewardsClaimed[user][actionType][today] = claimedToday + rewardAmount;
            }

            // Process reward
            lastActionTime[user][actionType] = block.timestamp;
            totalRewardsClaimed[user] += rewardAmount;
            sptToken.mint(user, rewardAmount);

            emit RewardClaimed(user, actionType, rewardAmount);
        }
    }

    // ============================================================================
    // ADMIN CONFIGURATION
    // ============================================================================

    function setRewardAmount(ActionType actionType, uint256 newAmount) external onlyOwner {
        rewardAmounts[actionType] = newAmount;
        emit RewardAmountUpdated(actionType, newAmount);
    }

    function setCooldown(ActionType actionType, uint256 cooldownSeconds) external onlyOwner {
        actionCooldowns[actionType] = cooldownSeconds;
        emit CooldownUpdated(actionType, cooldownSeconds);
    }

    function setDailyLimit(ActionType actionType, uint256 limitAmount) external onlyOwner {
        dailyLimits[actionType] = limitAmount;
        emit DailyLimitUpdated(actionType, limitAmount);
    }

    // ============================================================================
    // VIEW FUNCTIONS
    // ============================================================================

    function getRemainingDailyRewards(address user, ActionType actionType) 
        external view returns (uint256) 
    {
        uint256 dailyLimit = dailyLimits[actionType];
        if (dailyLimit == 0) return type(uint256).max;

        uint256 today = block.timestamp / 1 days;
        uint256 claimed = dailyRewardsClaimed[user][actionType][today];

        return dailyLimit > claimed ? dailyLimit - claimed : 0;
    }

    function getUserBalance(address user) external view returns (uint256) {
        return sptToken.balanceOf(user);
    }
}