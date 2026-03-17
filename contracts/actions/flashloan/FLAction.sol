// SPDX-License-Identifier: MIT
pragma solidity =0.8.24;

import { IFlashLoanBase } from "../../interfaces/flashloan/IFlashLoanBase.sol";
import { IERC3156FlashLender } from "../../interfaces/flashloan/IERC3156FlashLender.sol";
import { IERC3156FlashBorrower } from "../../interfaces/flashloan/IERC3156FlashBorrower.sol";

import { IFlashLoans } from "../../interfaces/protocols/balancer/IFlashLoans.sol";
import { IUniswapV3Pool } from "../../interfaces/protocols/uniswap/v3/IUniswapV3Pool.sol";


import { IVaultMain } from "../../interfaces/protocols/balancerV3/IVaultMain.sol";
import { IERC20 } from "../../interfaces/token/IERC20.sol";

import { ActionBase } from "../ActionBase.sol";
import { ReentrancyGuard } from "../../_vendor/openzeppelin/ReentrancyGuard.sol";
import { TokenUtils } from "../../utils/token/TokenUtils.sol";
import { FLHelper } from "./helpers/FLHelper.sol";

/// @title Action that gets and receives FL from different variety of sources
contract FLAction is ActionBase, ReentrancyGuard, IFlashLoanBase, FLHelper {
    using TokenUtils for address;

    /// @dev FL Initiator must be this contract
    error UntrustedInitiator();
    /// @dev Caller in these functions must be relevant FL source address
    error UntrustedLender();
    // Wrong FL payback amount sent
    error WrongPaybackAmountError();
    // When FL source is not found
    error NonexistentFLSource();

    enum FLSource {
        EMPTY,
        AAVEV2,
        BALANCER,
        GHO,
        MAKER,
        AAVEV3,
        UNIV3,
        SPARK,
        MORPHO_BLUE,
        CURVEUSD,
        BALANCER_V3
    }

    /// @inheritdoc ActionBase
    function actionType() public pure override returns (uint8) {
        return uint8(ActionType.FL_ACTION);
    }

    // solhint-disable-next-line no-empty-blocks
    function executeActionDirect(bytes memory _callData) public payable override { }

    /// @inheritdoc ActionBase
    /// @notice This action doesn't use flParamGetterAddr and flParamGetterData
    /// @notice flParamGetterData is used to choose between FL providers
    function executeAction(
        bytes memory _callData,
        bytes32[] memory,
        uint8[] memory,
        bytes32[] memory
    ) public payable override returns (bytes32) {
        FlashLoanParams memory params = abi.decode(_callData, (FlashLoanParams));
        FLSource flSource = FLSource(uint8(bytes1(params.flParamGetterData)));

        handleFlashloan(params, flSource);

        return bytes32(params.amounts[0]);
    }

    function handleFlashloan(FlashLoanParams memory _flParams, FLSource _source) internal {
        // if (_source == FLSource.AAVEV2) {
        //     _flAaveV2(_flParams);
        // } else if (_source == FLSource.BALANCER) {
        //     _flBalancer(_flParams);
        // } else {
        //     revert NonexistentFLSource();
        // }
    }

    
    
    /// @notice Gets a FL from Balancer and returns back the execution to the action address
    function _flBalancer(FlashLoanParams memory _flParams) internal {
        IFlashLoans(VAULT_ADDR)
            .flashLoan(address(this), _flParams.tokens, _flParams.amounts, _flParams.recipeData);

        emit ActionEvent("FLAction", abi.encode("BALANCER", _flParams));
    }

    /// @notice Gets a FL from Balancer V3 and returns back the execution to the action address
    function _flBalancerV3(FlashLoanParams memory _flParams) internal {
        IVaultMain(BALANCER_V3_VAULT_ADDR)
            .unlock(abi.encodeWithSelector(this.receiveFlashLoanBalancerV3.selector, _flParams));

        emit ActionEvent("FLAction", abi.encode("BALANCER_V3", _flParams));
    }

    /// @notice Gets a GHO FL from Gho Flash Minter
    function _flGho(FlashLoanParams memory _flParams) internal {
        IERC3156FlashLender(GHO_FLASH_MINTER_ADDR)
            .flashLoan(
                IERC3156FlashBorrower(address(this)),
                GHO_ADDR,
                _flParams.amounts[0],
                _flParams.recipeData
            );

        emit ActionEvent("FLAction", abi.encode("GHO", _flParams.amounts[0]));
    }

    /// @notice Gets a DAI flash loan from Maker and returns back the execution to the action address
    /// @param _flParams All the amounts/tokens and related aave fl data
    function _flMaker(FlashLoanParams memory _flParams) internal {
        IERC3156FlashLender(DSS_FLASH_ADDR)
            .flashLoan(
                IERC3156FlashBorrower(address(this)),
                DAI_ADDR,
                _flParams.amounts[0],
                _flParams.recipeData
            );

        emit ActionEvent("FLAction", abi.encode("MAKER", _flParams.amounts[0]));
    }

    function _flUniV3(FlashLoanParams memory _flParams) internal {
        // modes aren't used so we set them to later know starting balances
        _flParams.modes = new uint256[](2);
        _flParams.modes[0] =
            _flParams.amounts[0] > 0 ? _flParams.tokens[0].getBalance(address(this)) : 0;
        _flParams.modes[1] =
            _flParams.amounts[1] > 0 ? _flParams.tokens[1].getBalance(address(this)) : 0;

        /// @dev FlashLoanParams.tokens, first two array indexes contain tokens, third index contains pool address
        IUniswapV3Pool(_flParams.tokens[2])
            .flash(address(this), _flParams.amounts[0], _flParams.amounts[1], abi.encode(_flParams));

        emit ActionEvent("FLAction", abi.encode("UNIV3", _flParams.amounts[0]));
    }

    function _flCurveUSD(FlashLoanParams memory _params) internal {
        IERC3156FlashLender(CURVEUSD_FLASH_ADDR)
            .flashLoan(
                IERC3156FlashBorrower(address(this)),
                CURVEUSD_ADDR,
                _params.amounts[0],
                _params.recipeData
            );

        emit ActionEvent("FLAction", abi.encode("CURVEUSD", _params.amounts[0]));
    }

    /// @notice Aave callback function that formats and calls back RecipeExecutor
    /// FLSource == AAVE | SPARK
    function executeOperation(
        address[] memory _assets,
        uint256[] memory _amounts,
        uint256[] memory _fees,
        address _initiator,
        bytes memory _params
    ) public nonReentrant returns (bool) {
        if (
            msg.sender != AAVE_LENDING_POOL && msg.sender != AAVE_V3_LENDING_POOL
                && msg.sender != SPARK_LENDING_POOL
        ) {
            revert UntrustedLender();
        }
        if (_initiator != address(this)) {
            revert UntrustedInitiator();
        }

        (Recipe memory currRecipe, address wallet) = abi.decode(_params, (Recipe, address));
        uint256[] memory balancesBefore = new uint256[](_assets.length);
        // Send FL amounts to user wallet
        for (uint256 i = 0; i < _assets.length; ++i) {
            _assets[i].withdrawTokens(wallet, _amounts[i]);
            balancesBefore[i] = _assets[i].getBalance(address(this));
        }

        _executeRecipe(wallet, _getWalletType(wallet), currRecipe, _amounts[0] + _fees[0]);

        // return FL
        for (uint256 i = 0; i < _assets.length; i++) {
            uint256 paybackAmount = _amounts[i] + _fees[i];
            bool correctAmount =
                _assets[i].getBalance(address(this)) == paybackAmount + balancesBefore[i];

            if (_assets[i] == ST_ETH_ADDR && !correctAmount) {
                flFeeFaucet.my2Wei(ST_ETH_ADDR);
                correctAmount = true;
            }
            if (!correctAmount) {
                revert WrongPaybackAmountError();
            }

            _assets[i].approveToken(address(msg.sender), paybackAmount);
        }

        return true;
    }

    /// @notice Balancer V3 FL callback function that formats and calls back RecipeExecutor
    /// FLSource == BALANCER_V3
    function receiveFlashLoanBalancerV3(FlashLoanParams memory _userData) external nonReentrant {
        if (msg.sender != BALANCER_V3_VAULT_ADDR) {
            revert UntrustedLender();
        }

        (Recipe memory currRecipe, address wallet) =
            abi.decode(_userData.recipeData, (Recipe, address));

        uint256[] memory balancesBefore = new uint256[](_userData.tokens.length);
        for (uint256 i = 0; i < _userData.tokens.length; i++) {
            balancesBefore[i] = _userData.tokens[i].getBalance(address(this));
            // Send token from the vault directly to the wallet
            IVaultMain(BALANCER_V3_VAULT_ADDR)
                .sendTo(IERC20(_userData.tokens[i]), wallet, _userData.amounts[i]);
        }

        _executeRecipe(wallet, _getWalletType(wallet), currRecipe, _userData.amounts[0]);

        for (uint256 i = 0; i < _userData.tokens.length; i++) {
            uint256 paybackAmount = _userData.amounts[i];

            if (_userData.tokens[i].getBalance(address(this)) != paybackAmount + balancesBefore[i])
            {
                revert WrongPaybackAmountError();
            }
            // Send tokens back to Balancer V3 Vault - repay the loan
            _userData.tokens[i].withdrawTokens(BALANCER_V3_VAULT_ADDR, paybackAmount);
            // Settle the repayment
            IVaultMain(BALANCER_V3_VAULT_ADDR).settle(IERC20(_userData.tokens[i]), paybackAmount);
        }
    }

    /// @notice Balancer FL callback function that formats and calls back RecipeExecutor
    /// FLSource == BALANCER
    function receiveFlashLoan(
        address[] memory _tokens,
        uint256[] memory _amounts,
        uint256[] memory _feeAmounts,
        bytes memory _userData
    ) external nonReentrant {
        if (msg.sender != VAULT_ADDR) {
            revert UntrustedLender();
        }
        (Recipe memory currRecipe, address wallet) = abi.decode(_userData, (Recipe, address));

        uint256[] memory balancesBefore = new uint256[](_tokens.length);
        for (uint256 i = 0; i < _tokens.length; i++) {
            _tokens[i].withdrawTokens(wallet, _amounts[i]);
            balancesBefore[i] = _tokens[i].getBalance(address(this));
        }

        _executeRecipe(wallet, _getWalletType(wallet), currRecipe, _amounts[0] + _feeAmounts[0]);

        for (uint256 i = 0; i < _tokens.length; i++) {
            uint256 paybackAmount = _amounts[i] + (_feeAmounts[i]);

            if (_tokens[i].getBalance(address(this)) != paybackAmount + balancesBefore[i]) {
                revert WrongPaybackAmountError();
            }

            _tokens[i].withdrawTokens(address(VAULT_ADDR), paybackAmount);
        }
    }

    /// @notice ERC3156 callback function that formats and calls back RecipeExecutor
    /// FLSource == MAKER | GHO | CURVEUSD
    function onFlashLoan(
        address _initiator,
        address _token,
        uint256 _amount,
        uint256 _fee,
        bytes calldata _data
    ) external nonReentrant returns (bytes32) {
        if (
            msg.sender != DSS_FLASH_ADDR && msg.sender != GHO_FLASH_MINTER_ADDR
                && msg.sender != CURVEUSD_FLASH_ADDR
        ) {
            revert UntrustedLender();
        }
        if (_initiator != address(this)) {
            revert UntrustedInitiator();
        }

        (Recipe memory currRecipe, address wallet) = abi.decode(_data, (Recipe, address));
        _token.withdrawTokens(wallet, _amount);
        uint256 balanceBefore = _token.getBalance(address(this));

        uint256 paybackAmount = _amount + _fee;

        _executeRecipe(wallet, _getWalletType(wallet), currRecipe, paybackAmount);

        if (_token.getBalance(address(this)) != paybackAmount + balanceBefore) {
            revert WrongPaybackAmountError();
        }

        if (msg.sender == CURVEUSD_FLASH_ADDR) {
            _token.withdrawTokens(msg.sender, paybackAmount);
        } else {
            _token.approveToken(msg.sender, paybackAmount);
        }

        return keccak256("ERC3156FlashBorrower.onFlashLoan");
    }

   

    function onMorphoFlashLoan(uint256 assets, bytes calldata data) external nonReentrant {
        if (msg.sender != MORPHO_BLUE_ADDR) {
            revert UntrustedLender();
        }
        (bytes memory taskData, address token) = abi.decode(data, (bytes, address));
        (Recipe memory currRecipe, address wallet) = abi.decode(taskData, (Recipe, address));

        token.withdrawTokens(wallet, assets);

        uint256 balanceBefore = token.getBalance(address(this));

        _executeRecipe(wallet, _getWalletType(wallet), currRecipe, assets);

        if (token.getBalance(address(this)) != assets + balanceBefore) {
            revert WrongPaybackAmountError();
        }

        token.approveToken(MORPHO_BLUE_ADDR, assets);
    }
}
