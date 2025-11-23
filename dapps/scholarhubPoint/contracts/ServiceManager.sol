// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface IScholarPoint {
    function burnFrom(address from, uint256 amount) external;

    function balanceOf(address account) external view returns (uint256);
}

/**
 * @title ServiceManager
 * @dev Manages premium service access through SPT token burning
 * @notice This is the sole authorized burner of SPT tokens. Creates deflationary
 *         pressure and token utility by consuming SPT for platform features.
 */
contract ServiceManager is Ownable, ReentrancyGuard {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice ScholarPoint token contract interface
    IScholarPoint public sptToken;

    /// @notice Backend services authorized to grant/consume services
    mapping(address => bool) public serviceProviders;

    /// @notice Premium features available for purchase with SPT
    enum ServiceType {
        AI_FEEDBACK, // AI-powered content analysis and suggestions
        HIGHLIGHT_ADVANCED, // Advanced post highlighting features
        STATISTICS_ACCESS, // Detailed analytics dashboard
        PREMIUM_POST, // Post in exclusive categories
        PROFILE_BOOST, // Increased profile visibility
        CUSTOM_BADGE, // Personalized profile badge
        AD_FREE_MONTH, // Remove advertisements
        PRIORITY_SUPPORT // Expedited customer service
    }

    /// @notice SPT cost per service type
    mapping(ServiceType => uint256) public serviceCosts;

    /// @notice Record of a service purchase transaction
    struct ServicePurchase {
        address user;
        ServiceType serviceType;
        uint256 amount;
        uint256 timestamp;
        uint256 expiryTimestamp; // 0 for one-time consumables
    }

    /// @notice Complete purchase history for analytics
    ServicePurchase[] public purchases;

    /// @notice Active service subscriptions: user => service => expiry timestamp
    mapping(address => mapping(ServiceType => uint256)) public userServices;

    /// @notice Total SPT burned per user (gamification/leaderboard)
    mapping(address => uint256) public totalBurned;

    /// @notice Platform-wide burn counter
    uint256 public globalTotalBurned;

    /// @notice Burn statistics per service type
    mapping(ServiceType => uint256) public serviceBurnTotals;

    // ============================================================================
    // EVENTS
    // ============================================================================

    event ServiceProviderAdded(address indexed provider);
    event ServiceProviderRemoved(address indexed provider);
    event ServicePurchased(
        address indexed user,
        ServiceType indexed serviceType,
        uint256 cost,
        uint256 expiryTimestamp
    );
    event ServiceCostUpdated(ServiceType indexed serviceType, uint256 newCost);
    event TokensBurned(address indexed user, uint256 amount);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /**
     * @dev Initializes service marketplace with default pricing
     * @param _sptToken Address of the ScholarPoint token contract
     * @notice Pricing designed to balance accessibility with token value
     */
    constructor(address _sptToken) Ownable(msg.sender) {
        require(_sptToken != address(0), "SM: Invalid token address");
        sptToken = IScholarPoint(_sptToken);

        // Configure service costs (in wei, 1 ether = 1 SPT)
        serviceCosts[ServiceType.AI_FEEDBACK] = 5 ether; // Per use
        serviceCosts[ServiceType.HIGHLIGHT_ADVANCED] = 10 ether; // Per use
        serviceCosts[ServiceType.STATISTICS_ACCESS] = 15 ether; // Per month
        serviceCosts[ServiceType.PREMIUM_POST] = 8 ether; // Per post
        serviceCosts[ServiceType.PROFILE_BOOST] = 20 ether; // Per week
        serviceCosts[ServiceType.CUSTOM_BADGE] = 50 ether; // Permanent
        serviceCosts[ServiceType.AD_FREE_MONTH] = 30 ether; // Per month
        serviceCosts[ServiceType.PRIORITY_SUPPORT] = 25 ether; // Per month
    }

    // ============================================================================
    // SERVICE PROVIDER MANAGEMENT
    // ============================================================================

    /**
     * @notice Authorizes backend service to grant/consume services
     * @dev Providers validate purchases and manage subscriptions
     * @param _provider Address to authorize
     */
    function addServiceProvider(address _provider) external onlyOwner {
        require(_provider != address(0), "SM: Invalid provider");
        require(!serviceProviders[_provider], "SM: Already a provider");
        serviceProviders[_provider] = true;
        emit ServiceProviderAdded(_provider);
    }

    /**
     * @notice Revokes service provider privileges
     * @param _provider Address to deauthorize
     */
    function removeServiceProvider(address _provider) external onlyOwner {
        require(serviceProviders[_provider], "SM: Not a provider");
        serviceProviders[_provider] = false;
        emit ServiceProviderRemoved(_provider);
    }

    // ============================================================================
    // SERVICE PURCHASE
    // ============================================================================

    /**
     * @notice Purchases subscription-based service with SPT tokens
     * @dev Burns tokens and activates service for specified duration
     * @param serviceType Service to purchase
     * @param durationDays Subscription length (0 = permanent)
     */
    function purchaseService(
        ServiceType serviceType,
        uint256 durationDays
    ) external nonReentrant {
        address user = msg.sender;
        uint256 cost = serviceCosts[serviceType];
        require(cost > 0, "SM: Service not available");
        require(
            sptToken.balanceOf(user) >= cost,
            "SM: Insufficient SPT balance"
        );

        // Calculate expiry (max uint256 = permanent)
        uint256 expiryTimestamp = durationDays > 0
            ? block.timestamp + (durationDays * 1 days)
            : type(uint256).max;

        _burnTokens(user, cost);

        userServices[user][serviceType] = expiryTimestamp;

        purchases.push(
            ServicePurchase({
                user: user,
                serviceType: serviceType,
                amount: cost,
                timestamp: block.timestamp,
                expiryTimestamp: expiryTimestamp
            })
        );

        emit ServicePurchased(user, serviceType, cost, expiryTimestamp);
    }

    // ============================================================================
    // ADMIN CONFIGURATION
    // ============================================================================

    /**
     * @notice Updates pricing for a service
     * @param serviceType Service to reprices
     * @param newCost New cost in wei (1 ether = 1 SPT)
     */
    function setServiceCost(
        ServiceType serviceType,
        uint256 newCost
    ) external onlyOwner {
        serviceCosts[serviceType] = newCost;
        emit ServiceCostUpdated(serviceType, newCost);
    }

    /**
     * @notice Batch updates multiple service prices
     * @dev Gas optimization for platform-wide pricing adjustments
     * @param serviceTypes Array of services to update
     * @param newCosts Array of corresponding prices
     */
    function batchSetServiceCosts(
        ServiceType[] calldata serviceTypes,
        uint256[] calldata newCosts
    ) external onlyOwner {
        require(
            serviceTypes.length == newCosts.length,
            "SM: Array length mismatch"
        );
        for (uint256 i = 0; i < serviceTypes.length; i++) {
            serviceCosts[serviceTypes[i]] = newCosts[i];
            emit ServiceCostUpdated(serviceTypes[i], newCosts[i]);
        }
    }

    /**
     * @notice Extends user's existing subscription
     * @dev Admin function for customer service or promotions
     * @param user User to grant extension
     * @param serviceType Service to extend
     * @param additionalDays Days to add to current expiry
     */
    function extendService(
        address user,
        ServiceType serviceType,
        uint256 additionalDays
    ) external onlyOwner {
        require(user != address(0), "SM: Invalid user");
        require(additionalDays > 0, "SM: Invalid duration");
        uint256 currentExpiry = userServices[user][serviceType];
        require(currentExpiry > 0, "SM: Service not active");

        // Skip extension for permanent services
        if (currentExpiry == type(uint256).max) return;

        // Extend from current expiry or now, whichever is later
        uint256 baseTime = currentExpiry > block.timestamp
            ? currentExpiry
            : block.timestamp;
        userServices[user][serviceType] = baseTime + (additionalDays * 1 days);
    }

    /**
     * @notice Immediately revokes user's service access
     * @dev Used for policy violations or refunds
     * @param user User to revoke from
     * @param serviceType Service to revoke
     */
    function revokeService(
        address user,
        ServiceType serviceType
    ) external onlyOwner {
        require(user != address(0), "SM: Invalid user");
        userServices[user][serviceType] = 0;
    }

    // ============================================================================
    // VIEW FUNCTIONS
    // ============================================================================

    /**
     * @notice Checks if user has active access to service
     * @param user Address to check
     * @param serviceType Service to check
     * @return True if service is active and not expired
     */
    function hasActiveService(
        address user,
        ServiceType serviceType
    ) external view returns (bool) {
        uint256 expiry = userServices[user][serviceType];
        if (expiry == 0) return false;
        if (expiry == type(uint256).max) return true;
        return block.timestamp < expiry;
    }

    /**
     * @notice Returns service expiry timestamp for user
     * @param user Address to query
     * @param serviceType Service to check
     * @return Expiry timestamp (0 = not owned, max uint256 = permanent)
     */
    function getServiceExpiry(
        address user,
        ServiceType serviceType
    ) external view returns (uint256) {
        return userServices[user][serviceType];
    }

    /**
     * @notice Calculates remaining days of service subscription
     * @param user Address to check
     * @param serviceType Service to check
     * @return Days remaining (0 = expired, max uint256 = permanent)
     */
    function getRemainingDays(
        address user,
        ServiceType serviceType
    ) external view returns (uint256) {
        uint256 expiry = userServices[user][serviceType];
        if (expiry == 0) return 0;
        if (expiry == type(uint256).max) return type(uint256).max;
        if (block.timestamp >= expiry) return 0;
        return (expiry - block.timestamp) / 1 days;
    }

    /**
     * @notice Returns total number of purchases made
     * @return Purchase array length
     */
    function getTotalPurchases() external view returns (uint256) {
        return purchases.length;
    }

    /**
     * @notice Retrieves specific purchase record
     * @param index Purchase array index
     * @return user Address of purchaser
     * @return serviceType Type of service purchased
     * @return amount SPT amount burned
     * @return timestamp Purchase time
     * @return expiryTimestamp Service expiry time
     */
    function getPurchase(
        uint256 index
    )
        external
        view
        returns (
            address user,
            ServiceType serviceType,
            uint256 amount,
            uint256 timestamp,
            uint256 expiryTimestamp
        )
    {
        require(index < purchases.length, "SM: Invalid index");
        ServicePurchase memory purchase = purchases[index];
        return (
            purchase.user,
            purchase.serviceType,
            purchase.amount,
            purchase.timestamp,
            purchase.expiryTimestamp
        );
    }

    /**
     * @notice Retrieves user's recent purchases
     * @dev Returns purchases in reverse chronological order
     * @param user Address to query
     * @param limit Maximum number of results
     * @return Array of purchase records
     */
    function getUserPurchases(
        address user,
        uint256 limit
    ) external view returns (ServicePurchase[] memory) {
        uint256 count = 0;
        for (uint256 i = 0; i < purchases.length; i++) {
            if (purchases[i].user == user) count++;
        }

        uint256 resultSize = count > limit ? limit : count;
        ServicePurchase[] memory result = new ServicePurchase[](resultSize);

        uint256 resultIndex = 0;
        for (
            uint256 i = purchases.length;
            i > 0 && resultIndex < resultSize;
            i--
        ) {
            if (purchases[i - 1].user == user) {
                result[resultIndex] = purchases[i - 1];
                resultIndex++;
            }
        }
        return result;
    }

    /**
     * @notice Lists all services currently active for user
     * @param user Address to query
     * @return activeServices Array of service types
     * @return expiries Corresponding expiry timestamps
     */
    function getUserActiveServices(
        address user
    ) external view returns (ServiceType[] memory, uint256[] memory) {
        uint256 activeCount = 0;
        for (uint256 i = 0; i <= uint256(ServiceType.PRIORITY_SUPPORT); i++) {
            uint256 expiry = userServices[user][ServiceType(i)];
            if (
                expiry > 0 &&
                (expiry == type(uint256).max || block.timestamp < expiry)
            ) {
                activeCount++;
            }
        }

        ServiceType[] memory activeServices = new ServiceType[](activeCount);
        uint256[] memory expiries = new uint256[](activeCount);

        uint256 index = 0;
        for (uint256 i = 0; i <= uint256(ServiceType.PRIORITY_SUPPORT); i++) {
            ServiceType serviceType = ServiceType(i);
            uint256 expiry = userServices[user][serviceType];
            if (
                expiry > 0 &&
                (expiry == type(uint256).max || block.timestamp < expiry)
            ) {
                activeServices[index] = serviceType;
                expiries[index] = expiry;
                index++;
            }
        }
        return (activeServices, expiries);
    }

    /**
     * @notice Returns platform-wide burn statistics
     * @return totalGlobalBurned Total SPT burned across all services
     * @return serviceTypeBurns Array of burns per service type
     */
    function getBurnStats()
        external
        view
        returns (uint256 totalGlobalBurned, uint256[] memory serviceTypeBurns)
    {
        serviceTypeBurns = new uint256[](8);
        for (uint256 i = 0; i <= uint256(ServiceType.PRIORITY_SUPPORT); i++) {
            serviceTypeBurns[i] = serviceBurnTotals[ServiceType(i)];
        }
        return (globalTotalBurned, serviceTypeBurns);
    }

    /**
     * @notice Returns user's current SPT balance
     * @param user Address to query
     * @return Balance in wei
     */
    function getUserBalance(address user) external view returns (uint256) {
        return sptToken.balanceOf(user);
    }

    /**
     * @notice Checks if user has sufficient SPT for service
     * @param user Address to check
     * @param serviceType Service to check affordability
     * @return True if user can afford service
     */
    function canAffordService(
        address user,
        ServiceType serviceType
    ) external view returns (bool) {
        uint256 cost = serviceCosts[serviceType];
        return sptToken.balanceOf(user) >= cost;
    }

    // ============================================================================
    // SERVICE PROVIDER ACTIONS
    // ============================================================================

    /**
     * @notice Grants service to user (with optional token burn)
     * @dev Used by providers for promotions or backend-initiated grants
     * @param user User receiving service
     * @param serviceType Service to grant
     * @param durationDays Subscription length (0 = permanent)
     * @param shouldBurn Whether to burn tokens from user
     */
    function grantService(
        address user,
        ServiceType serviceType,
        uint256 durationDays,
        bool shouldBurn
    ) external nonReentrant {
        require(serviceProviders[msg.sender], "SM: Caller not authorized");
        require(user != address(0), "SM: Invalid user");

        uint256 cost = serviceCosts[serviceType];

        if (shouldBurn) {
            require(
                sptToken.balanceOf(user) >= cost,
                "SM: Insufficient balance"
            );
            _burnTokens(user, cost);
        }

        uint256 expiryTimestamp = durationDays > 0
            ? block.timestamp + (durationDays * 1 days)
            : type(uint256).max;

        userServices[user][serviceType] = expiryTimestamp;

        purchases.push(
            ServicePurchase({
                user: user,
                serviceType: serviceType,
                amount: shouldBurn ? cost : 0,
                timestamp: block.timestamp,
                expiryTimestamp: expiryTimestamp
            })
        );

        emit ServicePurchased(
            user,
            serviceType,
            shouldBurn ? cost : 0,
            expiryTimestamp
        );
    }

    /**
     * @notice Consumes one-time service and burns tokens
     * @dev Used for pay-per-use services like AI feedback
     * @param user User consuming service
     * @param serviceType Service to consume
     */
    function consumeService(
        address user,
        ServiceType serviceType
    ) external nonReentrant {
        require(serviceProviders[msg.sender], "SM: Caller not authorized");
        require(user != address(0), "SM: Invalid user");

        uint256 cost = serviceCosts[serviceType];
        require(cost > 0, "SM: Service not available");
        require(sptToken.balanceOf(user) >= cost, "SM: Insufficient balance");

        _burnTokens(user, cost);
        serviceBurnTotals[serviceType] += cost;

        purchases.push(
            ServicePurchase({
                user: user,
                serviceType: serviceType,
                amount: cost,
                timestamp: block.timestamp,
                expiryTimestamp: 0
            })
        );

        emit ServicePurchased(user, serviceType, cost, 0);
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /**
     * @dev Burns tokens and updates statistics
     * @param user Address to burn from
     * @param amount Amount to burn in wei
     */
    function _burnTokens(address user, uint256 amount) internal {
        sptToken.burnFrom(user, amount);
        totalBurned[user] += amount;
        globalTotalBurned += amount;
        emit TokensBurned(user, amount);
    }
}
