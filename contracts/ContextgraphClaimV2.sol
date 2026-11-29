// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

interface IContextgraphNodes {
    function ownerOf(uint256 tokenId) external view returns (address);
    function graphOf(uint256 tokenId) external view returns (uint256);
    function isSealed(uint256 graph) external view returns (bool);
    function graphEnd(uint256 graph) external view returns (uint256);
    function verdictOf(uint256 graph) external view returns (uint256);
    function isHub(uint256 tokenId) external view returns (bool);
}

/// @title Contextgraph Claim V2 (klaim $CTX) - contextgraph.art
/// @notice Salinan ContextgraphClaim v1, diarahkan ke NodesV2 dan
///         token CTX yang sama. Semua tarif, fee, dan fase identik.
/// @notice Klaim $CTX untuk pemegang Node Contextgraph:
///         - Sekali per tokenId, hanya untuk Node dari Graph yang
///           sudah TERSEGEL, mengikuti pemilik Node saat ini. NFT
///           tidak dibakar.
///         - FASE KLAIM berjalan tiap 6 jam (fase = timestamp /
///           21600). Node baru bisa diklaim setelah fase berjalan
///           melewati minimal SATU pergantian fase sejak Graph-nya
///           tersegel: fase matang = fase segel + 1. Graph tersegel
///           09:00 UTC, jadi Node-nya terbuka mulai fase 12:00 UTC
///           hari yang sama.
///         - Nilai mengikuti verdict Graph (dari kontrak NFT):
///           Isolated = 2.500 CTX, Linked = 12.500 CTX,
///           Networked = 60.000 CTX. HUB mengalahkan verdict:
///           250.000 CTX.
///         - Fee klaim (immutable): Node biasa membayar feeLow
///           (setara Rp3.000 dalam BNB saat deploy); Node Hub
///           membayar feeHigh (setara Rp6.000, tepat 2x feeLow).
///           Fee dibayar bersama panggilan dan diteruskan INSTAN
///           ke wallet proyek dalam transaksi yang sama.
///         - Pool CTX adalah saldo token kontrak ini; owner
///           mengisi pool dengan transfer CTX biasa (belum diisi
///           saat deploy).
///         - Klaim tertutup saat deploy (claimOpen = false).
///         - Anti-bot: pemanggil kontrak ditolak (tx.origin).
contract ContextgraphClaimV2 is Ownable {
    IERC20 public immutable token;
    IContextgraphNodes public immutable nodes;
    address public immutable feeWallet;
    uint256 public immutable feeLowWei;
    uint256 public immutable feeHighWei;

    uint256 public constant PHASE = 21_600; // fase klaim 6 jam

    uint256 public constant ISOLATED_AMOUNT = 2_500 * 10 ** 18;
    uint256 public constant LINKED_AMOUNT = 12_500 * 10 ** 18;
    uint256 public constant NETWORKED_AMOUNT = 60_000 * 10 ** 18;
    uint256 public constant HUB_AMOUNT = 250_000 * 10 ** 18;

    bool public claimOpen; // false saat deploy
    uint256 public totalClaimed;

    mapping(uint256 => bool) public claimedById;

    event Claimed(address indexed wallet, uint256 tokenId, uint256 amount, uint256 fee);
    event ClaimOpenUpdated(bool open);

    error ClaimNotOpen();
    error ContractCallsNotAllowed();
    error NotOwner();
    error AlreadyClaimed();
    error GraphNotSealed();
    error ClaimPhaseNotMature();
    error WrongFee();
    error PoolInsufficient();
    error FeeTransferFailed();
    error TokenTransferFailed();

    constructor(
        address nodes_,
        address token_,
        address feeWallet_,
        uint256 feeLowWei_,
        uint256 feeHighWei_
    ) Ownable(msg.sender) {
        nodes = IContextgraphNodes(nodes_);
        token = IERC20(token_);
        feeWallet = feeWallet_;
        feeLowWei = feeLowWei_;
        feeHighWei = feeHighWei_;
    }

    function setClaimOpen(bool open) external onlyOwner {
        claimOpen = open;
        emit ClaimOpenUpdated(open);
    }

    /// @notice Fee tier bawah (Node biasa, setara Rp3.000).
    function claimFee() external view returns (uint256) {
        return feeLowWei;
    }

    /// @notice Fee tier atas (Node Hub, setara Rp6.000).
    function claimFeeHigh() external view returns (uint256) {
        return feeHighWei;
    }

    /// @notice Fase klaim yang sedang berjalan (timestamp / 21600).
    function currentPhase() public view returns (uint256) {
        return block.timestamp / PHASE;
    }

    /// @notice Fase saat Graph tersegel (akhir Graph / 21600).
    function sealPhaseOf(uint256 graph) public view returns (uint256) {
        return nodes.graphEnd(graph) / PHASE;
    }

    /// @notice Fase pertama sebuah Node boleh diklaim:
    ///         fase segel + 1.
    function maturePhaseOf(uint256 graph) public view returns (uint256) {
        return sealPhaseOf(graph) + 1;
    }

    /// @notice Fee yang berlaku untuk sebuah Node menurut
    ///         kelasnya (Hub membayar fee tinggi).
    function feeFor(uint256 tokenId) public view returns (uint256) {
        return nodes.isHub(tokenId) ? feeHighWei : feeLowWei;
    }

    /// @notice Nilai klaim sebuah Node: Hub mengalahkan verdict;
    ///         selain itu mengikuti verdict Graph-nya.
    function claimAmount(uint256 tokenId) public view returns (uint256) {
        if (nodes.isHub(tokenId)) return HUB_AMOUNT;
        uint256 v = nodes.verdictOf(nodes.graphOf(tokenId));
        if (v == 3) return NETWORKED_AMOUNT;
        if (v == 2) return LINKED_AMOUNT;
        return ISOLATED_AMOUNT;
    }

    /// @notice Apakah klaim sebuah Node sudah bisa dilakukan
    ///         sekarang (di luar status claimOpen dan kepemilikan):
    ///         Graph tersegel, fase sudah matang, belum diklaim.
    function claimable(uint256 tokenId) public view returns (bool) {
        uint256 graph = nodes.graphOf(tokenId);
        if (graph == 0 || claimedById[tokenId]) return false;
        if (!nodes.isSealed(graph)) return false;
        return currentPhase() >= maturePhaseOf(graph);
    }

    function poolBalance() public view returns (uint256) {
        return token.balanceOf(address(this));
    }

    function claim(uint256 tokenId) external payable {
        if (tx.origin != msg.sender) revert ContractCallsNotAllowed();
        if (!claimOpen) revert ClaimNotOpen();
        if (nodes.ownerOf(tokenId) != msg.sender) revert NotOwner();
        uint256 graph = nodes.graphOf(tokenId);
        if (graph == 0 || !nodes.isSealed(graph)) {
            revert GraphNotSealed();
        }
        if (currentPhase() < maturePhaseOf(graph)) {
            revert ClaimPhaseNotMature();
        }
        if (claimedById[tokenId]) revert AlreadyClaimed();
        uint256 fee = feeFor(tokenId);
        if (msg.value != fee) revert WrongFee();
        uint256 amount = claimAmount(tokenId);
        if (poolBalance() < amount) revert PoolInsufficient();

        claimedById[tokenId] = true;
        totalClaimed += 1;

        (bool ok, ) = payable(feeWallet).call{value: msg.value}("");
        if (!ok) revert FeeTransferFailed();
        if (!token.transfer(msg.sender, amount)) {
            revert TokenTransferFailed();
        }
        emit Claimed(msg.sender, tokenId, amount, msg.value);
    }
}
