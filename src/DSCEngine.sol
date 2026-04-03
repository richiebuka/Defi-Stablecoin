// SPDX-License-Identifier: MIT

// This is considered an Exogenous, Decentralized, Anchored (pegged), Crypto Collateralized low volatility coin

// Layout of Contract:
// version
// imports
// interfaces, libraries, contracts
// errors
// Type declarations
// State variables
// Events
// Modifiers
// Functions

// Layout of Functions:
// constructor
// receive function (if exists)
// fallback function (if exists)
// external
// public
// internal
// private
// view & pure functions

pragma solidity ^0.8.30;

import {DecentralizedStableCoin} from "./DecentralizedStableCoin.sol";
import {ReentrancyGuard} from "@openzeppelin/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "@chainlink/interfaces/AggregatorV3Interface.sol";
import {OracleLib} from "./libraries/OracleLib.sol";

/*
 * @title DSCEngine
 * @author Ebuka Richard
 *
 * The system is designed to be as minimal as possible, and have the tokens maintain a 1 token == $1 peg at all times.
 * This is a stablecoin with the properties:
 * - Exogenously Collateralized
 * - Dollar Pegged
 * - Algorithmically Stable
 *
 * It is similar to DAI if DAI had no governance, no fees, and was backed by only WETH and WBTC.
 *
 * Our DSC system should always be "overcollateralized". At no point, should the value of
 * all collateral < the $ backed value of all the DSC.
 *
 * @notice This contract is the core of the Decentralized Stablecoin system. It handles all the logic
 * for minting and redeeming DSC, as well as depositing and withdrawing collateral.
 * @notice This contract is based on the MakerDAO DSS system
 */

contract DSCEngine is ReentrancyGuard {
    ///////////////////
    //     Errors    //
    ///////////////////
    error DSCEngine__MustBeAboveZero();
    error DSCEngine__TokenAddressesAndPriceFeedAddressesMustBeSameLength();
    error DSCEngine__NotAllowedToken();
    error DSCEngine__TransferFailed();
    error DSCEngine__BreaksHealthFactor();
    error DSCEngine__MintFailed();
    error DSCEngine__HealthFactorOk(uint256 healthFactor);
    error DSCEngine__HealthFactorNotImproved();

    //////////////////
    //     Types    //
    //////////////////
    using OracleLib for AggregatorV3Interface;

    ////////////////////////////
    //     State Variables    //
    ////////////////////////////
    uint256 private constant ADDITIONAL_FEED_PRECISION = 1e10; // Chainlink price feeds have 8 decimals, we want to convert it to 18 decimals to be consistent with the rest of our system
    uint256 private constant PRECISION = 1e18;
    uint256 private constant LIQUIDATION_THRESHOLD = 50; // 200% collaterization ratio
    uint256 private constant LIQUIDATION_PRECISION = 100;
    uint256 private constant MIN_HEALTH_FACTOR = 1e18;
    uint256 private constant LIQUIDATION_BONUS = 10; // 10% bonus for liquidators

    mapping(address token => address priceFeed) private sPriceFeeds;
    DecentralizedStableCoin private immutable I_DSC;
    mapping(address user => mapping(address token => uint256 amount)) private sCollateralDeposited;
    mapping(address user => uint256 amountDscMinted) private sDscMinted;
    address[] private sCollateralTokens;

    ///////////////////
    //     Events    //
    ///////////////////
    event CollateralDeposited(address indexed user, address indexed token, uint256 indexed amount);
    event CollateralRedeemed(address indexed redeemedFrom, address indexed redeemedTo, address indexed token, uint256 amount);

    ///////////////////
    //   Modifiers   //
    ///////////////////
    modifier mustBeAboveZero(uint256 amount) {
        _mustBeAboveZero(amount);
        _;
    }

    modifier isAllowedToken(address token) {
        // check if the token is allowed to be used as collateral
        _isAllowedToken(token);
        _;
    }

    //////////////////////
    //     Functions    //
    //////////////////////
    constructor(address[] memory tokenAddressess, address[] memory priceFeedAddresses, address dscAddress) {
        // check if the tokenAddressess and priceFeedAddresses arrays are the same length
        if (tokenAddressess.length != priceFeedAddresses.length) {
            revert DSCEngine__TokenAddressesAndPriceFeedAddressesMustBeSameLength();
        }
        // USD Price Feeds
        // loop through the tokenAddressess and priceFeedAddresses arrays and add them to the sPriceFeeds mapping
        for (uint256 i = 0; i < tokenAddressess.length; i++) {
            sPriceFeeds[tokenAddressess[i]] = priceFeedAddresses[i];
            sCollateralTokens.push(tokenAddressess[i]);
        }
        I_DSC = DecentralizedStableCoin(dscAddress);
    }

    ///////////////////////////////////////
    //    Public & External Functions    //
    ///////////////////////////////////////
    /**
     *
     * @param tokenCollateralAddress The address of the token to deposit as collateral. Must be an allowed token
     * @param amountCollateral The amount of collateral to deposit. Must be above zero
     * @param amountDscToMint The amount of DSC to mint. Must be above zero.  
     * The user must have enough collateral to mint this amount of DSC.
     * The user's health factor must be above the minimum health factor after minting this amount of DSC
     * @notice This function will deposit collateral and mint DSC in a single transaction.
     */
    function depositCollateralAndMintDsc(
        address tokenCollateralAddress,
        uint256 amountCollateral,
        uint256 amountDscToMint
    ) external {
        depositCollateral(tokenCollateralAddress, amountCollateral);
        mintDsc(amountDscToMint);
    }

    /**
     * @notice Follows Checks-Effects-Interactions pattern
     * @param tokenCollateralAddress The address of the token to deposit as collateral
     * @param amountCollateral The amount of collateral to deposit
     */
    function depositCollateral(address tokenCollateralAddress, uint256 amountCollateral)
        public
        mustBeAboveZero(amountCollateral)
        isAllowedToken(tokenCollateralAddress)
        nonReentrant
    {
        // update the user's collateral balance
        sCollateralDeposited[msg.sender][tokenCollateralAddress] += amountCollateral;
        emit CollateralDeposited(msg.sender, tokenCollateralAddress, amountCollateral);

        // transfer the collateral from the user to the DSCEngine contract
        bool success = IERC20(tokenCollateralAddress).transferFrom(msg.sender, address(this), amountCollateral);
        if (!success) {
            revert DSCEngine__TransferFailed();
        }
    }

    /**
     *
     * @param tokencollateralAddress the collateral address to redeem
     * @param amountCollateral amount of collateral to redeem
     * @param amountDscToBurn amount of DSC to burn
     * @notice This function burns DSC and redeems underlying collateral in a single transaction
     */
    function redeemCollateralForDsc(address tokencollateralAddress, uint256 amountCollateral, uint256 amountDscToBurn)
        external
    {
        burnDsc(amountDscToBurn);
        redeemCollateral(tokencollateralAddress, amountCollateral);
    }

    /**
     * 
     * @param tokenCollateralAddress the collateral address to redeem
     * @param amountCollateral amount of collateral to redeem
     * the amountCollateral must be above 0
     */
    function redeemCollateral(address tokenCollateralAddress, uint256 amountCollateral)
        public
        mustBeAboveZero(amountCollateral)
        nonReentrant
    {
        _redeemCollateral(msg.sender, msg.sender, tokenCollateralAddress, amountCollateral);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    /**
     * @param amountDscToMint The amount of DSC you want to mint
     * You can only mint DSC if you have enough collateral
     */
    function mintDsc(uint256 amountDscToMint) public mustBeAboveZero(amountDscToMint) nonReentrant {
        // update the user's minted DSC balance
        sDscMinted[msg.sender] += amountDscToMint;
        _revertIfHealthFactorIsBroken(msg.sender);

        bool minted = I_DSC.mint(msg.sender, amountDscToMint);
        if (!minted) {
            revert DSCEngine__MintFailed();
        }
    }

    /**
     * 
     * @param amount the amount of Dsc to burn
     */
    function burnDsc(uint256 amount) public mustBeAboveZero(amount) {
        _burnDsc(msg.sender, msg.sender, amount);
        _revertIfHealthFactorIsBroken(msg.sender); // I don't think this check will ever fail.
    }

    /**
     * 
     * @param collateral The ERC20 token address of the collateral you're using to make the protocol solvent again.
     * This is collateral that you're going to take from the user who is insolvent.
     * In return, you have to burn your DSC to pay off their debt, but you don't pay off your own.
     * @param user The user who is insolvent. They have to have a _healthFactor below MIN_HEALTH_FACTOR.
     * @param debtToCover debtToCover: The amount of DSC you want to burn to cover the user's debt.
     * 
     * @notice You can partially liquidate a user
     * @notice you'll get a 10% LIQUIDATION_BONUS for taking the user's collateral
     * @notice This function working assumes the protocol will be roughly 200% overcollaterized
     * in order for this to work.
     * @notice A known bug would be if the protocol were 100% or less collaterized, 
     * then we wouldn't be able to incentivize the liquidators.
     * for example: if the price of the collateral plummeted before anyone could be liquidated.
     */
    function liquidate(address collateral, address user, uint256 debtToCover) external mustBeAboveZero(debtToCover) nonReentrant {
        uint256 startingUserHealthFactor = _healthFactor(user);
        if (startingUserHealthFactor >= MIN_HEALTH_FACTOR) {
            revert DSCEngine__HealthFactorOk(startingUserHealthFactor);
        }

        uint256 tokenAmountFromDebtCovered = getTokenAmountFromUsd(collateral, debtToCover);

        uint256 bonusCollateral = (tokenAmountFromDebtCovered * LIQUIDATION_BONUS) / LIQUIDATION_PRECISION;

        uint256 totalCollateralToRedeem = tokenAmountFromDebtCovered + bonusCollateral;

        _burnDsc(user, msg.sender, debtToCover);
        _redeemCollateral(user, msg.sender, collateral, totalCollateralToRedeem);

        uint256 endingUserHealthFactor = _healthFactor(user);
        if (endingUserHealthFactor <= startingUserHealthFactor) {
            revert DSCEngine__HealthFactorNotImproved();
        }
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    /////////////////////////////////////////
    //     Private & Internal Functions    //
    /////////////////////////////////////////
    /**
     * @dev Check if the amount is above zero. If it is not, revert the transaction.
     * @param amount the amount to check
     */
    function _mustBeAboveZero(uint256 _amount) internal pure {
        if (_amount <= 0) {
            revert DSCEngine__MustBeAboveZero();
        }
    }

    /**
     * @dev Check if the token is allowed to be used as collateral. This is done by checking if the token has a price feed in the sPriceFeeds mapping.
     * If the token does not have a price feed, it is not allowed to be used as collateral and the function will revert.
     * @param token the address of the token to check
     */
    function _isAllowedToken(address token) internal view {
        if (sPriceFeeds[token] == address(0)) {
            revert DSCEngine__NotAllowedToken();
        }
    }

    // check if the user's health factor is above the minimum health factor
    // if it is not, revert the transaction
    function _revertIfHealthFactorIsBroken(address user) internal view {
        uint256 userHealthFactor = _healthFactor(user);
        if (userHealthFactor < MIN_HEALTH_FACTOR) {
            revert DSCEngine__BreaksHealthFactor();
        }
    }
    
    function _healthFactor(address user) private view returns (uint256) {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = _getAccountInformation(user);
        return _calculateHealthFactor(totalDscMinted, collateralValueInUsd);
    }

    /**
     * @dev This function calculates the health factor of a user based on their total minted DSC and the total value of their collateral in USD.
     * The health factor is a measure of how close a user is to being undercollateralized. If the health factor is below 1, the user can be liquidated.
     * The health factor is calculated as follows:
     * (collateral value in USD * LIQUIDATION_THRESHOLD) / total DSC minted
     * The LIQUIDATION_THRESHOLD is a percentage that determines how much of a buffer the user has before they can be liquidated. 
     * For example, if the LIQUIDATION_THRESHOLD is 50, then the user can be liquidated if their collateral value in USD is less than 200% of their total DSC minted. 
     * This is because (collateral value in USD * 50) / total DSC minted < 1 is the same as collateral value in USD < (total DSC minted * 100) / 50, which simplifies to collateral value in USD < total DSC minted * 2.
     * @param totalDscMinted the total amount of DSC minted by the user
     * @param collateralValueInUsd the total value of the user's collateral in USD
     * @return the health factor of the user
     */
    function _calculateHealthFactor(uint256 totalDscMinted, uint256 collateralValueInUsd) internal pure returns (uint256) {
        if (totalDscMinted == 0) {
            return type(uint256).max;
        }
        uint256 collateralAdjustedForThreshold = (collateralValueInUsd * LIQUIDATION_THRESHOLD) / LIQUIDATION_PRECISION;
        return (collateralAdjustedForThreshold * PRECISION) / totalDscMinted;
    }

    // loop through the sCollateralDeposited mapping and get the total value of the user's collateral
    // loop through the sDscMinted mapping and get the total value of the user's minted DSC
    function _getAccountInformation(address user)
        private
        view
        returns (uint256 totalDscMinted, uint256 collateralValueInUsd)
    {
        totalDscMinted = sDscMinted[user];
        collateralValueInUsd = getAccountCollateralValue(user);
    }

    /**
     * @dev Redeem collateral for a user
     * @param from the address of the user whose collateral is being redeemed
     * @param to the address to which the collateral will be transferred
     * @param tokenCollateralAddress the address of the collateral token
     * @param amountCollateral the amount of collateral to redeem
     */
    function _redeemCollateral(address from, address to, address tokenCollateralAddress, uint256 amountCollateral) private {
        sCollateralDeposited[from][tokenCollateralAddress] -= amountCollateral;
        emit CollateralRedeemed(from, to, tokenCollateralAddress, amountCollateral);

        bool success = IERC20(tokenCollateralAddress).transfer(to, amountCollateral);
        if (!success) {
            revert DSCEngine__TransferFailed();
        }
    }

    /**
     * @dev Low-level internal function, do not call unless the function calling it 
     * is checking for health factor being broken.
     * @param onBehalfOf the address of the user whose DSC is being burned. This is not necessarily the same as the address of the caller because of liquidations.
     * @param dscFrom the address from which the DSC will be transferred. This is not necessarily the same as the address of the caller because of liquidations.
     * @param amountDscToBurn the amount of DSC to burn
     */
    function _burnDsc(address onBehalfOf, address dscFrom, uint256 amountDscToBurn) private {
        sDscMinted[onBehalfOf] -= amountDscToBurn;

        bool success = I_DSC.transferFrom(dscFrom, address(this), amountDscToBurn);
        if (!success) {
            revert DSCEngine__TransferFailed();
        }

        I_DSC.burn(amountDscToBurn);
    }

    ////////////////////////////////////////////////////
    //     Public & External View & Pure Functions    //
    ////////////////////////////////////////////////////
    /**
     * @dev Calculate the health factor of a user. This is a public function that can be called by anyone, but it is not meant to be called by external contracts. It is meant to be used for testing and debugging purposes.
     * @param totalDscMinted the total amount of DSC minted by the user
     * @param collateralValueInUsd the total value of the user's collateral in USD
     * @return the health factor of the user
     */
    function calculateHealthFactor(uint256 totalDscMinted, uint256 collateralValueInUsd) external pure returns (uint256) {
        return _calculateHealthFactor(totalDscMinted, collateralValueInUsd);
    }
    
    /**
     * @dev Get the total value of a user's collateral in USD
     * @param user the address of the user
     * @return totalCollateralValueInUsd the total value of the user's collateral in USD
     */
    function getAccountCollateralValue(address user) public view returns (uint256 totalCollateralValueInUsd) {
        for (uint256 i = 0; i < sCollateralTokens.length; i++) {
            address token = sCollateralTokens[i];
            uint256 amount = sCollateralDeposited[user][token];
            totalCollateralValueInUsd += getUsdValue(token, amount);
        }
        return totalCollateralValueInUsd;
    }

    /**
     * @dev Get the USD value of a given amount of a token
     * @param token the address of the token
     * @param amount the amount of the token
     * @return the USD value of the given amount of the token
     */
    function getUsdValue(address token, uint256 amount) public view returns (uint256) {
        AggregatorV3Interface priceFeed = AggregatorV3Interface(sPriceFeeds[token]);
        (, int256 price,,,) = priceFeed.staleCheckLatestRoundData();
        // casting to 'uint256' is safe because Chainlink price feeds will never return a negative price
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 priceInUsd = uint256(price);
        return ((priceInUsd * ADDITIONAL_FEED_PRECISION) * amount) / PRECISION;
    }

    /**
     * @dev Get the amount of a token you would get for a given USD amount
     * @param token the address of the token
     * @param usdAmountInWei the USD amount in wei (18 decimals)
     * @return the amount of the token you would get for the given USD amount
     */
    function getTokenAmountFromUsd(address token, uint256 usdAmountInWei) public view returns(uint256) {
        AggregatorV3Interface priceFeed = AggregatorV3Interface(sPriceFeeds[token]);
        (, int256 price,,,) = priceFeed.staleCheckLatestRoundData();
        // casting to 'uint256' is safe because Chainlink price feeds will never return a negative price
        // forge-lint: disable-next-line(unsafe-typecast)
        return (usdAmountInWei * PRECISION) / (uint256(price) * ADDITIONAL_FEED_PRECISION);
    }

    /**
     * @dev Get the price feed address for a given collateral token
     * @param token the address of the collateral token
     * @return the address of the price feed for the given collateral token
     */
    function getCollateralTokenPriceFeed(address token) external view returns (address) {
        return sPriceFeeds[token];
    }

    /**
     * @dev Get the total amount of DSC minted by a user and the total value of their collateral in USD
     * @param user the address of the user
     * @return the total amount of DSC minted by the user
     */
    function getAccountInformation(address user) external view returns(uint256 totalDscMinted, uint256 collateralValueInUsd) {
        return _getAccountInformation(user);
    }

    /**
     * @dev Get the amount of a specific collateral token deposited by a user
     * @param user the address of the user
     * @param token the address of the collateral token
     * @return the amount of the specified collateral token deposited by the user
     */
    function getCollateralBalanceOfUser(address user, address token) public view returns(uint256) {
        return sCollateralDeposited[user][token];
    }
     /**
     * @dev Get the list of all collateral tokens
     * @return an array of addresses of the collateral tokens
     */
    function getCollateralTokens() public view returns(address[] memory) {
        return sCollateralTokens;
    }

    /**
     * @dev Get the health factor of a user
     * @param user the address of the user
     * @return the health factor of the user
     */
    function getHealthFactor(address user) public view returns(uint256) {
        return _healthFactor(user);
    }
    
    function getPrecision() external pure returns (uint256) {
        return PRECISION;
    }

    function getAdditionalFeedPrecision() external pure returns (uint256) {
        return ADDITIONAL_FEED_PRECISION;
    }

    function getLiquidationThreshold() external pure returns (uint256) {
        return LIQUIDATION_THRESHOLD;
    }

    function getLiquidationBonus() external pure returns (uint256) {
        return LIQUIDATION_BONUS;
    }

    function getLiquidationPrecision() external pure returns (uint256) {
        return LIQUIDATION_PRECISION;
    }

    function getMinHealthFactor() external pure returns (uint256) {
        return MIN_HEALTH_FACTOR;
    }

     function getDsc() external view returns (address) {
        return address(I_DSC);
    }
}
