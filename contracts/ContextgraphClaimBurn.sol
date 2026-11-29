// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

interface ICtxNodes {
    function ownerOf(uint256 tokenId) external view returns (address);
    function graphOf(uint256 tokenId) external view returns (uint256);
    function isSealed(uint256 graph) external view returns (bool);
    function graphEnd(uint256 graph) external view returns (uint256);
    function verdictOf(uint256 graph) external view returns (uint256);
    function isHub(uint256 tokenId) external view returns (bool);
}

interface ICtxClaimOld {
    function claimedById(uint256 tokenId) external view returns (bool);
}

/// @title Contextgraph Claim Burn (klaim $CTX gabungan + burn harian)
/// @notice Kontrak klaim PENGGANTI untuk ketiga jalur Contextgraph
///         (Nodes v1, v2, v3). Aturan klaim sama persis dengan kontrak
///         lama: sekali per tokenId, Graph tersegel, matang satu fase
///         setelah segel (klaim buka 12:00 UTC hari segel), nilai
///         mengikuti verdict Graph kontrak NFT jalur itu (Isolated
///         2.500 / Linked 12.500 / Networked 60.000 CTX), Hub
///         250.000 CTX, fee immutable diteruskan instan, NFT tidak
///         dibakar, dan klaim yang sudah tercatat di kontrak lama
///         diakui (tidak bisa ganda).
///         BARU: jendela klaim tiap Graph TUTUP pukul 17:00 UTC di
///         hari segelnya (graphEnd 09:00 UTC + 8 jam). Untuk Graph
///         warisan yang sudah tersegel sebelum kontrak ini lahir,
///         batasnya adalah firstBurnTime (burn pertama bersama).
///         Setelah jendela tutup, burnUnclaimed(lane, graph) yang
///         permissionless membakar sisa alokasi Graph itu
///         (allocSum - claimedOld - claimedLive) ke alamat dead.
contract ContextgraphClaimBurn is Ownable {
    IERC20 public immutable token;
    address public immutable feeWallet;
    uint256 public immutable feeLowWei;
    uint256 public immutable feeHighWei;
    uint256 public immutable firstBurnTime;

    ICtxNodes[3] public lanes;
    ICtxClaimOld[3] public oldClaims;

    uint256 public constant PHASE = 21_600; // fase klaim 6 jam
    uint256 public constant BURN_DELAY = 8 hours; // 09:00 UTC + 8 jam = 17:00 UTC
    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;

    uint256 public constant ISOLATED_AMOUNT = 2_500 * 10 ** 18;
    uint256 public constant LINKED_AMOUNT = 12_500 * 10 ** 18;
    uint256 public constant NETWORKED_AMOUNT = 60_000 * 10 ** 18;
    uint256 public constant HUB_AMOUNT = 250_000 * 10 ** 18;

    bool public claimOpen; // false saat deploy
    uint256 public totalClaimed;
    uint256 public totalBurned;

    mapping(uint256 => mapping(uint256 => bool)) public claimedHere; // lane => tokenId
    mapping(uint256 => mapping(uint256 => bool)) public graphRegistered; // lane => graph
    mapping(uint256 => mapping(uint256 => bool)) public graphBurned; // lane => graph
    mapping(uint256 => mapping(uint256 => uint256)) public allocSum; // lane => graph
    mapping(uint256 => mapping(uint256 => uint256)) public claimedOldSum; // lane => graph
    mapping(uint256 => mapping(uint256 => uint256)) public claimedLive; // lane => graph

    event Claimed(address indexed wallet, uint256 lane, uint256 tokenId, uint256 amount, uint256 fee);
    event ClaimOpenUpdated(bool open);
    event GraphRegistered(uint256 lane, uint256 graph, uint256 alloc, uint256 claimedOld);
    event Burned(uint256 lane, uint256 graph, uint256 amount);

    error ClaimNotOpen();
    error ContractCallsNotAllowed();
    error BadLane();
    error NotOwner();
    error AlreadyClaimed();
    error GraphNotSealed();
    error ClaimPhaseNotMature();
    error ClaimWindowClosed();
    error WrongFee();
    error PoolInsufficient();
    error FeeTransferFailed();
    error TokenTransferFailed();
    error AlreadyRegistered();
    error NotRegistered();
    error AlreadyBurned();
    error BurnTooEarly();

    constructor(
        address token_,
        address feeWallet_,
        uint256 feeLowWei_,
        uint256 feeHighWei_,
        address[3] memory nodes_,
        address[3] memory oldClaims_,
        uint256 firstBurnTime_
    ) Ownable(msg.sender) {
        token = IERC20(token_);
        feeWallet = feeWallet_;
        feeLowWei = feeLowWei_;
        feeHighWei = feeHighWei_;
        firstBurnTime = firstBurnTime_;
        for (uint256 i = 0; i < 3; i++) {
            lanes[i] = ICtxNodes(nodes_[i]);
            oldClaims[i] = ICtxClaimOld(oldClaims_[i]);
        }
    }

    function setClaimOpen(bool open) external onlyOwner {
        claimOpen = open;
        emit ClaimOpenUpdated(open);
    }

    function claimFee() external view returns (uint256) {
        return feeLowWei;
    }

    function claimFeeHigh() external view returns (uint256) {
        return feeHighWei;
    }

    function currentPhase() public view returns (uint256) {
        return block.timestamp / PHASE;
    }

    /// @notice Batas akhir klaim sebuah Graph: 17:00 UTC hari segel
    ///         (graphEnd + 8 jam), dengan lantai firstBurnTime untuk
    ///         Graph warisan.
    function burnTime(uint256 lane, uint256 graph) public view returns (uint256) {
        uint256 t = lanes[lane].graphEnd(graph) + BURN_DELAY;
        return t < firstBurnTime ? firstBurnTime : t;
    }

    function feeFor(uint256 lane, uint256 tokenId) public view returns (uint256) {
        return lanes[lane].isHub(tokenId) ? feeHighWei : feeLowWei;
    }

    function claimAmount(uint256 lane, uint256 tokenId) public view returns (uint256) {
        ICtxNodes nodes = lanes[lane];
        if (nodes.isHub(tokenId)) return HUB_AMOUNT;
        uint256 v = nodes.verdictOf(nodes.graphOf(tokenId));
        if (v == 3) return NETWORKED_AMOUNT;
        if (v == 2) return LINKED_AMOUNT;
        return ISOLATED_AMOUNT;
    }

    function isClaimed(uint256 lane, uint256 tokenId) public view returns (bool) {
        return claimedHere[lane][tokenId] || oldClaims[lane].claimedById(tokenId);
    }

    function claimable(uint256 lane, uint256 tokenId) public view returns (bool) {
        if (lane >= 3) return false;
        ICtxNodes nodes = lanes[lane];
        uint256 graph = nodes.graphOf(tokenId);
        if (graph == 0 || isClaimed(lane, tokenId)) return false;
        if (!nodes.isSealed(graph)) return false;
        if (currentPhase() < nodes.graphEnd(graph) / PHASE + 1) return false;
        return block.timestamp < burnTime(lane, graph) && !graphBurned[lane][graph];
    }

    function poolBalance() public view returns (uint256) {
        return token.balanceOf(address(this));
    }

    function claim(uint256 lane, uint256 tokenId) external payable {
        if (tx.origin != msg.sender) revert ContractCallsNotAllowed();
        if (!claimOpen) revert ClaimNotOpen();
        if (lane >= 3) revert BadLane();
        ICtxNodes nodes = lanes[lane];
        if (nodes.ownerOf(tokenId) != msg.sender) revert NotOwner();
        uint256 graph = nodes.graphOf(tokenId);
        if (graph == 0 || !nodes.isSealed(graph)) revert GraphNotSealed();
        if (currentPhase() < nodes.graphEnd(graph) / PHASE + 1) {
            revert ClaimPhaseNotMature();
        }
        if (graphBurned[lane][graph] || block.timestamp >= burnTime(lane, graph)) {
            revert ClaimWindowClosed();
        }
        if (isClaimed(lane, tokenId)) revert AlreadyClaimed();
        uint256 fee = feeFor(lane, tokenId);
        if (msg.value != fee) revert WrongFee();
        uint256 amount = claimAmount(lane, tokenId);
        if (poolBalance() < amount) revert PoolInsufficient();

        claimedHere[lane][tokenId] = true;
        claimedLive[lane][graph] += amount;
        totalClaimed += 1;

        (bool ok, ) = payable(feeWallet).call{value: msg.value}("");
        if (!ok) revert FeeTransferFailed();
        if (!token.transfer(msg.sender, amount)) revert TokenTransferFailed();
        emit Claimed(msg.sender, lane, tokenId, amount, msg.value);
    }

    /// @notice Daftarkan angka final sebuah Graph tersegel di satu
    ///         jalur: total alokasi dan total yang sudah diklaim di
    ///         kontrak lama. Sekali saja per (lane, graph).
    function registerGraph(uint256 lane, uint256 graph, uint256 alloc, uint256 claimedOld) external onlyOwner {
        if (lane >= 3) revert BadLane();
        if (graphRegistered[lane][graph]) revert AlreadyRegistered();
        if (!lanes[lane].isSealed(graph)) revert GraphNotSealed();
        graphRegistered[lane][graph] = true;
        allocSum[lane][graph] = alloc;
        claimedOldSum[lane][graph] = claimedOld;
        emit GraphRegistered(lane, graph, alloc, claimedOld);
    }

    /// @notice Bakar sisa alokasi tak diklaim sebuah Graph ke alamat
    ///         dead. Permissionless, sekali, setelah burnTime.
    function burnUnclaimed(uint256 lane, uint256 graph) external {
        if (lane >= 3) revert BadLane();
        if (!graphRegistered[lane][graph]) revert NotRegistered();
        if (graphBurned[lane][graph]) revert AlreadyBurned();
        if (block.timestamp < burnTime(lane, graph)) revert BurnTooEarly();
        graphBurned[lane][graph] = true;
        uint256 amount = allocSum[lane][graph] - claimedOldSum[lane][graph] - claimedLive[lane][graph];
        if (amount > 0) {
            totalBurned += amount;
            if (!token.transfer(DEAD, amount)) revert TokenTransferFailed();
        }
        emit Burned(lane, graph, amount);
    }

    /// @notice Tarik token dari pool (hanya owner).
    function withdrawToken(address to, uint256 amount) external onlyOwner {
        if (!token.transfer(to, amount)) revert TokenTransferFailed();
    }
}
