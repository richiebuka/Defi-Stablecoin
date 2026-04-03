// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {DeployDSC} from "../script/DeployDSC.s.sol";
import {DecentralizedStableCoin} from "../src/DecentralizedStableCoin.sol";
import {DSCEngine} from "../src/DSCEngine.sol";
import {HelperConfig} from "../script/HelperConfig.s.sol";
import {ERC20Mock} from "@openzeppelin/mocks/token/ERC20Mock.sol";

contract DSCEngineTest is Test {
    DeployDSC deployer;
    DecentralizedStableCoin dsc;
    DSCEngine dsce;
    HelperConfig config;
    address ethUsdPriceFeed;
    address weth;
    address btcUsdPriceFeed;

    address public user = makeAddr("user");
    uint256 public constant STARTING_WETH_AMOUNT = 200e18;
    uint256 public constant APPROVAL_AMOUNT = 10e18;
    uint256 public constant DSC_MINT_AMOUNT = 1000e18;

    function setUp() external {
        deployer = new DeployDSC();
        (dsc, dsce, config) = deployer.run();
        (ethUsdPriceFeed, btcUsdPriceFeed, weth,,) = config.activeNetworkConfig();

        ERC20Mock(weth).mint(user, STARTING_WETH_AMOUNT);
    }

    modifier depositedCollateral() {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce), APPROVAL_AMOUNT);
        dsce.depositCollateral(weth, APPROVAL_AMOUNT);
        vm.stopPrank();
        _;
    }

    modifier mintedDsc() {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce), APPROVAL_AMOUNT);
        dsce.depositCollateralAndMintDsc(weth, APPROVAL_AMOUNT, DSC_MINT_AMOUNT);
        vm.stopPrank();
        _;
    }

    event CollateralDeposited(address indexed user, address indexed token, uint256 indexed amount);

    ///////////////////////
    //  Constructor Test //
    ///////////////////////
    // function testRevertIfTokenLengthDoesNtMatchPriceFeedLength() public {
    //     address[] memory tokenAddresses = new address[](1);
    //     tokenAddresses[0] = weth;

    //     address[] memory priceFeedAddresses = new address[](2);
    //     priceFeedAddresses[0] = ethUsdPriceFeed;
    //     priceFeedAddresses[1] = ethUsdPriceFeed;

    //     vm.expectRevert(DSCEngine.DSCEngine__TokenAddressesAndPriceFeedAddressesMustBeSameLength.selector);
    //     new DSCEngine(tokenAddresses, priceFeedAddresses, address(dsc));
    // }

    address[] public tokenAddresses;
    address[] public priceFeedAddresses;

    function testRevertIfTokenLengthDoesNotMatchPriceFeedLength() public {
        tokenAddresses.push(weth);
        priceFeedAddresses.push(ethUsdPriceFeed);
        priceFeedAddresses.push(btcUsdPriceFeed);

        vm.expectRevert(DSCEngine.DSCEngine__TokenAddressesAndPriceFeedAddressesMustBeSameLength.selector);
        new DSCEngine(tokenAddresses, priceFeedAddresses, address(dsc));
    }

    ///////////////////////
    //     Price Test    //
    ///////////////////////
    function testGetUsdValue() public view {
        uint256 ethAmount = 15e18;
        uint256 expectedUsdValue = 30000e18;
        uint256 actualUsdValue = dsce.getUsdValue(weth, ethAmount);
        assertEq(expectedUsdValue, actualUsdValue);
    }

    function testGetTokenAmountFromUsd() public view {
        uint256 usdAmount = 100 ether;
        uint256 expectedWeth = 0.05 ether;
        uint256 actualWeth = dsce.getTokenAmountFromUsd(weth, usdAmount);
        assertEq(expectedWeth, actualWeth);
    }

    ///////////////////////?///////
    //  Deposit Collateral Test  //
    ///////////////////////////////
    function testRevertsIfCollateralZero() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce), APPROVAL_AMOUNT);

        vm.expectRevert(DSCEngine.DSCEngine__MustBeAboveZero.selector);
        dsce.depositCollateral(address(weth), 0);
        vm.stopPrank();
    }
    
    function testRevertsWithUnapprovedCollateral() public {
        ERC20Mock ekrToken = new ERC20Mock("Ekrtoken", "EKR", user, APPROVAL_AMOUNT);

        vm.startPrank(user);
        vm.expectRevert(DSCEngine.DSCEngine__NotAllowedToken.selector);
        dsce.depositCollateral(address(ekrToken), APPROVAL_AMOUNT);
        vm.stopPrank();
    }

    function testCanDepositCollateralAndGetAccountInfo() public depositedCollateral {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = dsce.getAccountInformation(user);

        uint256 expectedTotalDscMinted = 0;
        uint256 expectedDepositAmount = dsce.getTokenAmountFromUsd(weth, collateralValueInUsd);
        assertEq(expectedTotalDscMinted, totalDscMinted);
        assertEq(APPROVAL_AMOUNT, expectedDepositAmount);
    }

    function testMintDsc() public depositedCollateral {
        vm.prank(user);
        dsce.mintDsc(DSC_MINT_AMOUNT);

        (uint256 totalDscMinted, ) = dsce.getAccountInformation(user);
        uint256 expectedTotalDscMinted = DSC_MINT_AMOUNT;
        uint256 actualTotalDscMinted = totalDscMinted;
        assertEq(expectedTotalDscMinted, actualTotalDscMinted);
    }

    function testBurnDsc() public mintedDsc {
        uint256 amountToBurn = 50e18;
        vm.startPrank(user);
        dsc.approve(address(dsce), amountToBurn);
        dsce.burnDsc(amountToBurn);
        vm.stopPrank();

        (uint256 totalDscMinted, ) = dsce.getAccountInformation(user);
        uint256 expectedTotalDscMinted = DSC_MINT_AMOUNT - amountToBurn;
        uint256 actualTotalDscMinted = totalDscMinted;
        assertEq(expectedTotalDscMinted, actualTotalDscMinted);
    }

    function testRedeemCollateral() public mintedDsc {
        uint256 amountToRedeem = 5e18;
        vm.startPrank(user);
        dsc.approve(address(dsce), amountToRedeem);
        dsce.redeemCollateral(weth, amountToRedeem);
        vm.stopPrank();

        uint256 expectedCollateralAmount = APPROVAL_AMOUNT - amountToRedeem;
        uint256 actualCollateralAmount = dsce.getCollateralBalanceOfUser(user, weth);
        assertEq(expectedCollateralAmount, actualCollateralAmount);
    }

    function testRevertIfHealthFactorIsBroken() public mintedDsc {
        uint256 amountToRedeem = 10e18;
        vm.startPrank(user);
        dsc.approve(address(dsce), amountToRedeem);
        vm.expectRevert(DSCEngine.DSCEngine__BreaksHealthFactor.selector);
        dsce.redeemCollateral(weth, amountToRedeem);
        vm.stopPrank();
    }

    function testDepositCollateralAndMintDsc() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce), APPROVAL_AMOUNT);
        dsce.depositCollateralAndMintDsc(weth, APPROVAL_AMOUNT, DSC_MINT_AMOUNT);
        vm.stopPrank();

        (uint256 totalDscMinted, ) = dsce.getAccountInformation(user);
        uint256 expectedCollateralAmount = APPROVAL_AMOUNT;
        uint256 expectedTotalDscMinted = DSC_MINT_AMOUNT;
        uint256 actualCollateralAmount = dsce.getCollateralBalanceOfUser(user, weth);
        uint256 actualTotalDscMinted = totalDscMinted;
        assertEq(expectedCollateralAmount, actualCollateralAmount);
        assertEq(expectedTotalDscMinted, actualTotalDscMinted);
    }

    function testRedeemCollateralAndBurnDsc() public mintedDsc {
        uint256 amountToRedeem = 9e18;
        uint256 amountToBurn = 500e18;

        vm.startPrank(user);
        dsc.approve(address(dsce), amountToRedeem);
        dsc.approve(address(dsce), amountToBurn);
        dsce.redeemCollateralForDsc(weth, amountToRedeem, amountToBurn);
        vm.stopPrank();

        (uint256 totalDscMinted, ) = dsce.getAccountInformation(user);
        uint256 expectedCollateralAmount = APPROVAL_AMOUNT - amountToRedeem;
        uint256 expectedTotalDscMinted = DSC_MINT_AMOUNT - amountToBurn;
        uint256 actualCollateralAmount = dsce.getCollateralBalanceOfUser(user, weth);
        uint256 actualTotalDscMinted = totalDscMinted;
        assertEq(expectedCollateralAmount, actualCollateralAmount);
        assertEq(expectedTotalDscMinted, actualTotalDscMinted);
    }

    function testLiquidationFailsIfNotUnderCollateralized() public mintedDsc {
        address liquidator = makeAddr("liquidator");
        uint256 amountToLiquidate = 500e18;
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = dsce.getAccountInformation(user);
        uint256 expectedHealthFactor = dsce.calculateHealthFactor(totalDscMinted, collateralValueInUsd);

        vm.startPrank(liquidator);
        dsc.approve(address(dsce), amountToLiquidate);
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__HealthFactorOk.selector, expectedHealthFactor));
        dsce.liquidate(weth, user, amountToLiquidate);
        vm.stopPrank();
    }

    function testCollateralDepositedEventEmitted() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce), APPROVAL_AMOUNT);
        vm.expectEmit(true, true, true, true);
        emit CollateralDeposited(user, weth, APPROVAL_AMOUNT);
        dsce.depositCollateral(weth, APPROVAL_AMOUNT);
        vm.stopPrank();
    }

    function testCanGetaccountCollateralValueInUsd() public depositedCollateral {
        uint256 expectedCollateralValueInUsd = 20000e18;
        vm.prank(user);
        uint256 actualCollateralValueinUsd = dsce.getAccountCollateralValue(user);
        assertEq(expectedCollateralValueInUsd, actualCollateralValueinUsd);
    }
}