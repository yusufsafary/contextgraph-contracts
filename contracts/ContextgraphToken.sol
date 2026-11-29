// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title Contextgraph token (CTX) - contextgraph.art
/// @notice Token tetap 10 miliar CTX, seluruh supply dicetak ke
///         wallet proyek saat deploy. Tanpa mint lanjutan, tanpa
///         pajak transfer.
contract ContextgraphToken is ERC20 {
    uint256 public constant TOTAL_SUPPLY = 10_000_000_000 * 10 ** 18;

    constructor(address treasury) ERC20("Contextgraph", "CTX") {
        _mint(treasury, TOTAL_SUPPLY);
    }
}
