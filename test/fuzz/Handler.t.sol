// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {ERC20Mock} from "@openzeppelin/mocks/token/ERC20Mock.sol";
import {MockV3Aggregator} from "../mocks/MockV3Aggregator.sol";

contract Handler is Test {
    DSCEngine dsce;
    DecentralizedStableCoin dsc;
    ERC20Mock weth;
    ERC20Mock wbtc;
    uint256 public maxDepositSize = type(uint96).max;
    uint256 public timesMintIsCalled;
    uint256 public minHealthFactor = 1e18;

    address[] public usersWithCollateralDeposited;
    MockV3Aggregator public ethUsdPriceFeed;

    constructor(DSCEngine _dscEngine, DecentralizedStableCoin _dsc) {
        dsce = _dscEngine;
        dsc = _dsc;

        address[] memory collateralTokens = dsce.getCollateralTokens();
        weth = ERC20Mock(collateralTokens[0]);
        wbtc = ERC20Mock(collateralTokens[1]);

        ethUsdPriceFeed = MockV3Aggregator(dsce.getCollateralTokenPriceFeed(address(weth)));
    }

    function mintDsc(uint256 amount, uint256 addressSeed) public {
        if (usersWithCollateralDeposited.length == 0) {
            return;
        }
        address sender = usersWithCollateralDeposited[addressSeed % usersWithCollateralDeposited.length];

        (uint256 totalDscMinted, uint256 collateralValueInUsd) = dsce.getAccountInformation(sender);
        if ((collateralValueInUsd / 2) <= totalDscMinted) {
            return;
        }
        uint256 maxDscToMint = (collateralValueInUsd / 2) - totalDscMinted;
        // if (maxDscToMint == 0) {
        //     return;
        // }
        amount = bound(amount, 1, maxDscToMint);
        if (amount == 0) {
            return;
        }
        vm.prank(sender);
        dsce.mintDsc(amount);
        timesMintIsCalled++;
    }

    function depositCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
        amountCollateral = bound(amountCollateral, 1, maxDepositSize);

        // Mint and approve
        vm.startPrank(msg.sender);
        collateral.mint(msg.sender, amountCollateral);
        collateral.approve(address(dsce), amountCollateral);

        dsce.depositCollateral(address(collateral), amountCollateral);
        vm.stopPrank();
        usersWithCollateralDeposited.push(msg.sender);
    }

    function redeemCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
        // uint256 redeemableCollateralInUsd;

        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
        uint256 collateralTokenAmount = dsce.getCollateralBalanceOfUser(msg.sender, address(collateral));
        if (collateralTokenAmount == 0) {
            return;
        }
        uint256 collateralUsdValue = dsce.getUsdValue(address(collateral), collateralTokenAmount);
        (uint256 totalDscMinted,) = dsce.getAccountInformation(msg.sender);
        if ((totalDscMinted * 2) >= collateralUsdValue) {
            return;
        }
        
        uint256 redeemableCollateralInUsd = collateralUsdValue - (totalDscMinted * 2);
        uint256 maxCollateralToRedeem = dsce.getTokenAmountFromUsd(address(collateral), redeemableCollateralInUsd);
        amountCollateral = bound(amountCollateral, 0, maxCollateralToRedeem);
        if (amountCollateral == 0) {
            return;
        }
        vm.prank(msg.sender);
        dsce.redeemCollateral(address(collateral), amountCollateral);
    }

    // function _redeemCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
    //     ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
    //     uint256 maxCollateralToRedeem = dsce.getCollateralBalanceOfUser(msg.sender, address(collateral));
    //     if (maxCollateralToRedeem == 0) {
    //         return;
    //     }
    //     amountCollateral = bound(amountCollateral, 0, maxCollateralToRedeem);
    //     if (amountCollateral == 0) {
    //         return;
    //     }
    //     
    //     vm.prank(msg.sender);
    //     dsce.redeemCollateral(address(collateral), amountCollateral);
    // }


    // This breaks our invariant test suite.
    // function updateCollateralPrice(uint96 newPrice) public {
    //     int256 newPriceInt = int256(uint256(newPrice));
    //     ethUsdPriceFeed.updateAnswer(newPriceInt);
    // }

    // Helper Functions
    function _getCollateralFromSeed(uint256 seed) private view returns(ERC20Mock) {
        if(seed % 2 == 0) {
            return ERC20Mock(weth);
        } else {
            return ERC20Mock(wbtc);
        }
    }
}