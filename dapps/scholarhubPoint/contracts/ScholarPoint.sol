// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title ScholarPoint Token (SPT)
 * @dev ERC-20 reputation token for the ScholarHub platform
 * @notice SPT tokens represent user contributions and unlock platform features.
 *         Designed with controlled minting/burning and optional transfer restrictions.
 */
contract ScholarPoint is ERC20, Ownable {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice Addresses authorized to mint new tokens (e.g., RewardManager)
    mapping(address => bool) public minters;

    /// @notice Addresses authorized to burn tokens from users (e.g., ServiceManager)
    mapping(address => bool) public burners;

    /// @notice Maximum token supply cap. Set to 0 for unlimited supply
    uint256 public maxSupply;

    /// @notice Controls whether transfers are limited to whitelisted recipients
    bool public transfersRestricted = true;

    /// @notice Whitelist of addresses that can receive tokens when restrictions are active
    mapping(address => bool) public allowedRecipients;

    // ============================================================================
    // EVENTS
    // ============================================================================

    event MinterAdded(address indexed minter);
    event MinterRemoved(address indexed minter);
    event BurnerAdded(address indexed burner);
    event BurnerRemoved(address indexed burner);
    event RecipientWhitelisted(address indexed recipient, bool status);
    event TransfersRestrictedUpdated(bool restricted);
    event MaxSupplyUpdated(uint256 newMaxSupply);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /**
     * @dev Initializes the ScholarPoint token with optional supply cap
     * @param _maxSupply Maximum total supply (0 for unlimited)
     */
    constructor(
        uint256 _maxSupply
    ) ERC20("ScholarPoint", "SPT") Ownable(msg.sender) {
        maxSupply = _maxSupply;
    }

    // ============================================================================
    // MINTER MANAGEMENT
    // ============================================================================

    /**
     * @notice Authorizes an address to mint tokens
     * @dev Only callable by contract owner. Typically used to authorize the RewardManager
     * @param _minter Address to grant minting privileges
     */
    function addMinter(address _minter) external onlyOwner {
        require(_minter != address(0), "SPT: Invalid minter address");
        require(!minters[_minter], "SPT: Already a minter");
        minters[_minter] = true;
        emit MinterAdded(_minter);
    }

    /**
     * @notice Revokes minting privileges from an address
     * @param _minter Address to revoke privileges from
     */
    function removeMinter(address _minter) external onlyOwner {
        require(minters[_minter], "SPT: Not a minter");
        minters[_minter] = false;
        emit MinterRemoved(_minter);
    }

    // ============================================================================
    // BURNER MANAGEMENT
    // ============================================================================

    /**
     * @notice Authorizes an address to burn tokens from user accounts
     * @dev Only callable by contract owner. Typically used to authorize the ServiceManager
     * @param _burner Address to grant burning privileges
     */
    function addBurner(address _burner) external onlyOwner {
        require(_burner != address(0), "SPT: Invalid burner address");
        require(!burners[_burner], "SPT: Already a burner");
        burners[_burner] = true;
        emit BurnerAdded(_burner);
    }

    /**
     * @notice Revokes burning privileges from an address
     * @param _burner Address to revoke privileges from
     */
    function removeBurner(address _burner) external onlyOwner {
        require(burners[_burner], "SPT: Not a burner");
        burners[_burner] = false;
        emit BurnerRemoved(_burner);
    }

    // ============================================================================
    // MINTING & BURNING
    // ============================================================================

    /**
     * @notice Mints new tokens to a specified address
     * @dev Only callable by authorized minters. Respects maxSupply if set
     * @param to Recipient address
     * @param amount Number of tokens to mint
     */
    function mint(address to, uint256 amount) external {
        require(minters[msg.sender], "SPT: Caller is not a minter");
        require(to != address(0), "SPT: Mint to zero address");

        // Enforce supply cap if configured
        if (maxSupply > 0) {
            require(
                totalSupply() + amount <= maxSupply,
                "SPT: Exceeds max supply"
            );
        }

        _mint(to, amount);
    }

    /**
     * @notice Burns tokens from a user's balance
     * @dev Only callable by authorized burners. Used when users spend tokens on services
     * @param from Address to burn tokens from
     * @param amount Number of tokens to burn
     */
    function burnFrom(address from, uint256 amount) external {
        require(burners[msg.sender], "SPT: Caller is not a burner");
        require(from != address(0), "SPT: Burn from zero address");
        _burn(from, amount);
    }

    /**
     * @notice Allows users to voluntarily burn their own tokens
     * @param amount Number of tokens to burn
     */
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }

    // ============================================================================
    // TRANSFER RESTRICTIONS
    // ============================================================================

    /**
     * @notice Enables or disables transfer restrictions
     * @dev When enabled, tokens can only be sent to whitelisted addresses
     * @param _restricted True to enable restrictions, false to allow free transfers
     */
    function setTransfersRestricted(bool _restricted) external onlyOwner {
        transfersRestricted = _restricted;
        emit TransfersRestrictedUpdated(_restricted);
    }

    /**
     * @notice Adds or removes an address from the transfer whitelist
     * @dev Whitelisted addresses can receive tokens even when restrictions are active
     * @param recipient Address to modify
     * @param status True to whitelist, false to remove from whitelist
     */
    function setAllowedRecipient(
        address recipient,
        bool status
    ) external onlyOwner {
        require(recipient != address(0), "SPT: Invalid recipient");
        allowedRecipients[recipient] = status;
        emit RecipientWhitelisted(recipient, status);
    }

    /**
     * @dev Internal hook that enforces transfer restrictions
     * @notice Overrides OpenZeppelin's _update to control token movement
     *         - Minting and burning always allowed
     *         - Transfers only allowed to whitelisted recipients or owner when restricted
     */
    function _update(
        address from,
        address to,
        uint256 value
    ) internal virtual override {
        // Skip restrictions for minting (from == 0) and burning (to == 0)
        if (from != address(0) && to != address(0)) {
            if (transfersRestricted) {
                require(
                    allowedRecipients[to] || to == owner(),
                    "SPT: Transfers restricted to whitelisted recipients"
                );
            }
        }

        super._update(from, to, value);
    }

    // ============================================================================
    // ADMIN FUNCTIONS
    // ============================================================================

    /**
     * @notice Updates the maximum supply cap
     * @dev New cap must be >= current supply or 0 (unlimited)
     * @param _newMaxSupply New maximum supply value
     */
    function setMaxSupply(uint256 _newMaxSupply) external onlyOwner {
        require(
            _newMaxSupply == 0 || _newMaxSupply >= totalSupply(),
            "SPT: New max supply below current supply"
        );
        maxSupply = _newMaxSupply;
        emit MaxSupplyUpdated(_newMaxSupply);
    }

    // ============================================================================
    // VIEW FUNCTIONS
    // ============================================================================

    /**
     * @notice Checks if an address has minting privileges
     * @param account Address to check
     * @return True if address is an authorized minter
     */
    function isMinter(address account) external view returns (bool) {
        return minters[account];
    }

    /**
     * @notice Checks if an address has burning privileges
     * @param account Address to check
     * @return True if address is an authorized burner
     */
    function isBurner(address account) external view returns (bool) {
        return burners[account];
    }

    /**
     * @notice Calculates how many more tokens can be minted
     * @return Remaining mintable supply (max uint256 if unlimited)
     */
    function remainingSupply() external view returns (uint256) {
        if (maxSupply == 0) {
            return type(uint256).max;
        }
        return maxSupply - totalSupply();
    }
}
