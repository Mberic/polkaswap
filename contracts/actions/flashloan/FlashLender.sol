// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/interfaces/IERC3156FlashLender.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract FlashLender is IERC3156FlashLender {
    bytes32 private constant CALLBACK_SUCCESS = keccak256("ERC3156FlashBorrower.onFlashLoan");
    uint256 public constant feeBasisPoints = 10; // 0.1% fee

    function maxFlashLoan(address token) external view override returns (uint256) {
        return IERC20(token).balanceOf(address(this));
    }

    function flashFee(address token, uint256 amount) public pure override returns (uint256) {
        return (amount * feeBasisPoints) / 10000;
    }

    function flashLoan(
        IERC3156FlashBorrower receiver,
        address token,
        uint256 amount,
        bytes calldata data
    ) external override returns (bool) {
        uint256 fee = flashFee(token, amount);
        
        // 1. Transfer tokens to borrower
        require(IERC20(token).transfer(address(receiver), amount), "Transfer failed");

        // 2. Execute callback on borrower
        require(
            receiver.onFlashLoan(msg.sender, token, amount, fee, data) == CALLBACK_SUCCESS,
            "Invalid callback return value"
        );

        // 3. Pull tokens back (amount + fee)
        require(
            IERC20(token).transferFrom(address(receiver), address(this), amount + fee),
            "Repayment failed"
        );

        return true;
    }
}