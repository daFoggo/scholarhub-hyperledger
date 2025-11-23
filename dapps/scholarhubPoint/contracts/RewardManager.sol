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
 * @dev Controls SPT token distribution for user contributions on ScholarHub
 * @notice This is the sole authorized minter of SPT tokens. Implements cooldowns
 *         and daily limits to prevent reward farming and maintain token economics.
 */
contract RewardManager is Ownable, ReentrancyGuard {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice ScholarPoint token contract interface
    IScholarPoint public sptToken;

    /// @notice Backend services authorized to trigger reward distributions
    mapping(address => bool) public operators;

    /// @notice Platform actions that earn SPT rewards
    enum ActionType {
        POST_ARTICLE, // Publishing educational content
        RECEIVE_UPVOTE, // Community validation of quality
        HELPFUL_ANSWER, // Accepted answer to question
        ACCURATE_REPORT, // Valid content moderation report
        DAILY_LOGIN, // Daily engagement reward
        COMMENT_APPROVED, // Constructive comment contribution
        PROFILE_COMPLETE, // One-time profile setup reward
        REFERRAL_SUCCESS // Successful user referral
    }

    /// @notice SPT amount awarded per action type
    mapping(ActionType => uint256) public rewardAmounts;

    /// @notice Last claim timestamp for daily login per user
    mapping(address => uint256) public lastLoginClaim;

    /// @notice Cumulative rewards earned by each user
    mapping(address => uint256) public totalRewardsClaimed;

    /// @notice Minimum time between identical actions (anti-spam)
    mapping(ActionType => uint256) public actionCooldowns;

    /// @notice Tracks when user last performed each action type
    mapping(address => mapping(ActionType => uint256)) public lastActionTime;

    /// @notice Maximum SPT earnable per action per day (0 = unlimited)
    mapping(ActionType => uint256) public dailyLimits;

    /// @notice Tracks daily rewards claimed: user => action => day => amount
    mapping(address => mapping(ActionType => mapping(uint256 => uint256)))
        public dailyRewardsClaimed;

    // ============================================================================
    // EVENTS
    // ============================================================================

    event OperatorAdded(address indexed operator);
    event OperatorRemoved(address indexed operator);
    event RewardClaimed(
        address indexed user,
        ActionType actionType,
        uint256 amount
    );
    event RewardAmountUpdated(ActionType actionType, uint256 newAmount);
    event CooldownUpdated(ActionType actionType, uint256 newCooldown);
    event DailyLimitUpdated(ActionType actionType, uint256 newLimit);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /**
     * @dev Initializes reward system with default configurations
     * @param _sptToken Address of the ScholarPoint token contract
     * @notice Sets initial reward amounts, cooldowns, and daily limits based on tokenomics
     */
    constructor(address _sptToken) Ownable(msg.sender) {
        require(_sptToken != address(0), "RM: Invalid token address");
        sptToken = IScholarPoint(_sptToken);

        // Configure reward amounts (in wei, 1 ether = 1 SPT)
        rewardAmounts[ActionType.POST_ARTICLE] = 10 ether;
        rewardAmounts[ActionType.RECEIVE_UPVOTE] = 2 ether;
        rewardAmounts[ActionType.HELPFUL_ANSWER] = 5 ether;
        rewardAmounts[ActionType.ACCURATE_REPORT] = 5 ether;
        rewardAmounts[ActionType.DAILY_LOGIN] = 1 ether;
        rewardAmounts[ActionType.COMMENT_APPROVED] = 3 ether;
        rewardAmounts[ActionType.PROFILE_COMPLETE] = 20 ether;
        rewardAmounts[ActionType.REFERRAL_SUCCESS] = 15 ether;

        // Configure cooldowns (86400 seconds = 1 day)
        actionCooldowns[ActionType.DAILY_LOGIN] = 86400;

        // Configure daily limits to prevent farming
        dailyLimits[ActionType.RECEIVE_UPVOTE] = 50 ether; // Max 25 upvotes/day
        dailyLimits[ActionType.COMMENT_APPROVED] = 30 ether; // Max 10 comments/day
    }

    // ============================================================================
    // OPERATOR MANAGEMENT
    // ============================================================================

    /**
     * @notice Grants reward distribution privileges to backend service
     * @dev Operators validate off-chain actions before calling grantReward()
     * @param _operator Address to authorize (typically backend API server)
     */
    function addOperator(address _operator) external onlyOwner {
        require(_operator != address(0), "RM: Invalid operator");
        require(!operators[_operator], "RM: Already operator");
        operators[_operator] = true;
        emit OperatorAdded(_operator);
    }

    /**
     * @notice Revokes reward distribution privileges
     * @param _operator Address to deauthorize
     */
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
     * @dev Called by authorized operators after validating off-chain activity.
     *      Enforces cooldowns and daily limits to maintain token economics.
     * @param user Recipient of the reward
     * @param actionType Type of action completed
     */
    function grantReward(
        address user,
        ActionType actionType
    ) external nonReentrant {
        require(operators[msg.sender], "RM: Caller not authorized");
        require(user != address(0), "RM: Invalid user address");

        uint256 rewardAmount = rewardAmounts[actionType];
        require(rewardAmount > 0, "RM: Reward not configured");

        // Enforce cooldown period if configured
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

            dailyRewardsClaimed[user][actionType][today] =
                claimedToday +
                rewardAmount;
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
     * @dev Optimizes gas costs for batch operations. Skips invalid entries rather than reverting.
     * @param users Array of recipient addresses
     * @param actionTypes Array of corresponding action types
     */
    function grantBatchRewards(
        address[] calldata users,
        ActionType[] calldata actionTypes
    ) external nonReentrant {
        require(operators[msg.sender], "RM: Caller not authorized");
        require(
            users.length == actionTypes.length,
            "RM: Array length mismatch"
        );
        require(users.length <= 100, "RM: Batch too large");

        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];
            ActionType actionType = actionTypes[i];

            // Skip invalid entries
            if (user == address(0)) continue;

            uint256 rewardAmount = rewardAmounts[actionType];
            if (rewardAmount == 0) continue;

            // Check cooldown
            uint256 cooldown = actionCooldowns[actionType];
            if (
                cooldown > 0 &&
                block.timestamp < lastActionTime[user][actionType] + cooldown
            ) {
                continue;
            }

            // Check daily limit
            uint256 dailyLimit = dailyLimits[actionType];
            if (dailyLimit > 0) {
                uint256 today = block.timestamp / 1 days;
                uint256 claimedToday = dailyRewardsClaimed[user][actionType][
                    today
                ];

                if (claimedToday + rewardAmount > dailyLimit) continue;

                dailyRewardsClaimed[user][actionType][today] =
                    claimedToday +
                    rewardAmount;
            }

            // Process reward
            lastActionTime[user][actionType] = block.timestamp;
            totalRewardsClaimed[user] += rewardAmount;
            sptToken.mint(user, rewardAmount);

            emit RewardClaimed(user, actionType, rewardAmount);
        }
    }

    /**
     * @notice Allows users to directly claim their daily login reward
     * @dev Self-service claiming reduces backend load. Limited to once per 24 hours.
     */
    function claimDailyLogin() external nonReentrant {
        address user = msg.sender;

        require(
            block.timestamp >= lastLoginClaim[user] + 86400,
            "RM: Already claimed today"
        );

        uint256 rewardAmount = rewardAmounts[ActionType.DAILY_LOGIN];
        require(rewardAmount > 0, "RM: Daily login reward not set");

        lastLoginClaim[user] = block.timestamp;
        totalRewardsClaimed[user] += rewardAmount;

        sptToken.mint(user, rewardAmount);

        emit RewardClaimed(user, ActionType.DAILY_LOGIN, rewardAmount);
    }

    // ============================================================================
    // ADMIN CONFIGURATION
    // ============================================================================

    /**
     * @notice Updates reward amount for specific action type
     * @dev Used to adjust tokenomics based on platform growth
     * @param actionType Action to modify
     * @param newAmount New reward in wei (1 ether = 1 SPT)
     */
    function setRewardAmount(
        ActionType actionType,
        uint256 newAmount
    ) external onlyOwner {
        rewardAmounts[actionType] = newAmount;
        emit RewardAmountUpdated(actionType, newAmount);
    }

    /**
     * @notice Configures cooldown period for action type
     * @param actionType Action to modify
     * @param cooldownSeconds Time in seconds between allowed claims
     */
    function setCooldown(
        ActionType actionType,
        uint256 cooldownSeconds
    ) external onlyOwner {
        actionCooldowns[actionType] = cooldownSeconds;
        emit CooldownUpdated(actionType, cooldownSeconds);
    }

    /**
     * @notice Sets maximum daily earnings for action type
     * @param actionType Action to limit
     * @param limitAmount Maximum SPT per day (0 = unlimited)
     */
    function setDailyLimit(
        ActionType actionType,
        uint256 limitAmount
    ) external onlyOwner {
        dailyLimits[actionType] = limitAmount;
        emit DailyLimitUpdated(actionType, limitAmount);
    }

    // ============================================================================
    // VIEW FUNCTIONS
    // ============================================================================

    /**
     * @notice Checks if user is eligible for daily login reward
     * @param user Address to check
     * @return True if 24 hours have passed since last claim
     */
    function canClaimDailyLogin(address user) external view returns (bool) {
        return block.timestamp >= lastLoginClaim[user] + 86400;
    }

    /**
     * @notice Calculates remaining earnable rewards for today
     * @param user Address to check
     * @param actionType Action type to check
     * @return Remaining SPT available today (max uint256 if unlimited)
     */
    function getRemainingDailyRewards(
        address user,
        ActionType actionType
    ) external view returns (uint256) {
        uint256 dailyLimit = dailyLimits[actionType];
        if (dailyLimit == 0) return type(uint256).max;

        uint256 today = block.timestamp / 1 days;
        uint256 claimed = dailyRewardsClaimed[user][actionType][today];

        return dailyLimit > claimed ? dailyLimit - claimed : 0;
    }

    /**
     * @notice Returns user's current SPT token balance
     * @param user Address to query
     * @return Current balance in wei
     */
    function getUserBalance(address user) external view returns (uint256) {
        return sptToken.balanceOf(user);
    }
}
