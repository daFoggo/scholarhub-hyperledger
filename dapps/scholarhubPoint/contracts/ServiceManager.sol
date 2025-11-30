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
 * @dev Manages AI service access through SPT token burning
 */
contract ServiceManager is Ownable, ReentrancyGuard {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    IScholarPoint public sptToken;
    mapping(address => bool) public serviceProviders;

    /**
     * @notice AI services available for purchase with SPT
     */
    enum ServiceType {
        AI_RECOMMENDATION,      // Get scholarship recommendations
        AI_PROFILE_MATCHING    // Match profile with scholarship
    }

    mapping(ServiceType => uint256) public serviceCosts;

    struct ServicePurchase {
        address user;
        ServiceType serviceType;
        uint256 amount;
        uint256 timestamp;
        uint256 expiryTimestamp; // 0 for one-time use
    }

    ServicePurchase[] public purchases;
    mapping(address => mapping(ServiceType => uint256)) public userServices;
    mapping(address => uint256) public totalBurned;
    uint256 public globalTotalBurned;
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

    constructor(address _sptToken) Ownable(msg.sender) {
        require(_sptToken != address(0), "SM: Invalid token address");
        sptToken = IScholarPoint(_sptToken);

        // Pay-per-use pricing
        serviceCosts[ServiceType.AI_RECOMMENDATION] = 3 ether;      // 3 SPT
        serviceCosts[ServiceType.AI_PROFILE_MATCHING] = 5 ether;    // 5 SPT
    }

    // ============================================================================
    // SERVICE PROVIDER MANAGEMENT
    // ============================================================================

    function addServiceProvider(address _provider) external onlyOwner {
        require(_provider != address(0), "SM: Invalid provider");
        require(!serviceProviders[_provider], "SM: Already a provider");
        serviceProviders[_provider] = true;
        emit ServiceProviderAdded(_provider);
    }

    function removeServiceProvider(address _provider) external onlyOwner {
        require(serviceProviders[_provider], "SM: Not a provider");
        serviceProviders[_provider] = false;
        emit ServiceProviderRemoved(_provider);
    }

    // ============================================================================
    // SERVICE PURCHASE
    // ============================================================================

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

    function setServiceCost(
        ServiceType serviceType,
        uint256 newCost
    ) external onlyOwner {
        serviceCosts[serviceType] = newCost;
        emit ServiceCostUpdated(serviceType, newCost);
    }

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

    function extendService(
        address user,
        ServiceType serviceType,
        uint256 additionalDays
    ) external onlyOwner {
        require(user != address(0), "SM: Invalid user");
        require(additionalDays > 0, "SM: Invalid duration");
        uint256 currentExpiry = userServices[user][serviceType];
        require(currentExpiry > 0, "SM: Service not active");

        if (currentExpiry == type(uint256).max) return;

        uint256 baseTime = currentExpiry > block.timestamp
            ? currentExpiry
            : block.timestamp;
        userServices[user][serviceType] = baseTime + (additionalDays * 1 days);
    }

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

    function hasActiveService(
        address user,
        ServiceType serviceType
    ) external view returns (bool) {
        uint256 expiry = userServices[user][serviceType];
        if (expiry == 0) return false;
        if (expiry == type(uint256).max) return true;
        return block.timestamp < expiry;
    }

    function getServiceExpiry(
        address user,
        ServiceType serviceType
    ) external view returns (uint256) {
        return userServices[user][serviceType];
    }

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

    function getTotalPurchases() external view returns (uint256) {
        return purchases.length;
    }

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

    function getUserActiveServices(
        address user
    ) external view returns (ServiceType[] memory, uint256[] memory) {
        uint256 activeCount = 0;
        for (uint256 i = 0; i <= uint256(ServiceType.AI_PROFILE_MATCHING); i++) {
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
        for (uint256 i = 0; i <= uint256(ServiceType.AI_PROFILE_MATCHING); i++) {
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

    function getBurnStats()
        external
        view
        returns (uint256 totalGlobalBurned, uint256[] memory serviceTypeBurns)
    {
        serviceTypeBurns = new uint256[](2);
        for (uint256 i = 0; i <= uint256(ServiceType.AI_PROFILE_MATCHING); i++) {
            serviceTypeBurns[i] = serviceBurnTotals[ServiceType(i)];
        }
        return (globalTotalBurned, serviceTypeBurns);
    }

    function getUserBalance(address user) external view returns (uint256) {
        return sptToken.balanceOf(user);
    }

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

    function _burnTokens(address user, uint256 amount) internal {
        sptToken.burnFrom(user, amount);
        totalBurned[user] += amount;
        globalTotalBurned += amount;
        emit TokensBurned(user, amount);
    }
}