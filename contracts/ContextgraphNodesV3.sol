// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Strings.sol";

/// @title Contextgraph Nodes V3 (NODE) - contextgraph.art
/// @notice Penerus ContextgraphNodes v1 dengan parameter identik,
///         ditambah GERBANG GANDA. Satu Graph per hari di BNB Chain:
///         - Graph berjalan sejajar 09:00 UTC (16:00 WIB): Graph n
///           menempati [genesisStart + (n-1) hari, genesisStart + n
///           hari), genesisStart % 86400 == 32400. Graph yang
///           jendelanya lewat TERSEGEL permanen. Genesis ditetapkan
///           owner lewat openGenesis; mint TERTUTUP sampai owner
///           membukanya (mintOpen = false saat deploy).
///         - JALUR 1 - AGEN (sama seperti v1): memegang Agent ID
///           SPACE ID 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F.
///           Node pertama per wallet per Graph GRATIS lewat
///           mintFree (wajib menjawab soal anti-bot, salt
///           "CONTEXTGRAPH-Q"); berikutnya lewat mintPaid.
///         - JALUR 2 - PASS (baru): memegang minimal satu
///           Contextgraph Pass (CPASS). Tanpa soal anti-bot:
///           mintFreePass untuk Node pertama, mintPaidPass untuk
///           berikutnya.
///         - Harga dan kuota DIBAGI kedua jalur: hitungan per
///           wallet per Graph yang sama. Node pertama GRATIS di
///           jalur mana pun; ke-2..5 = 0,0002 BNB; ke-6..10 =
///           0,0004 BNB, dibayar PERSIS. Maksimum 10 Node per
///           wallet per Graph.
///         - Semua BNB mint berbayar diteruskan PENUH ke wallet
///           proyek (owner) dalam transaksi yang sama; saldo
///           kontrak 0.
///         - Seed per tokenId deterministik:
///           keccak256(kontrak, tokenId, minter). Jenis =
///           seed % 3 (0 Root, 1 Bridge, 2 Leaf). HUB bila
///           seed % 1000 >= 970, mengalahkan verdict kolektif.
///         - VERDICT Graph (verdictOf): dari peserta unik Graph itu
///           saat tersegel: di bawah 25 = Isolated (1), 25..100 =
///           Linked (2), di atas 100 = Networked (3). Sebelum
///           tersegel verdict Pending (0).
///         - Anti-bot tx.origin di semua jalur mint.
///         - JALUR 3 - BURN (baru di v3): setelah kuota 10 Node
///           reguler tercapai, wallet boleh menggambar sampai 5
///           Node ekstra per Graph dengan MEMBAKAR $CTX
///           (mintBurn untuk jalur agen dengan soal, mintBurnPass
///           untuk jalur Pass tanpa soal). Harga bakar ditetapkan
///           owner (burnPrice, awal 50.000 CTX), dibayar via
///           transferFrom ke alamat bakar 0x...dEaD. Node bakar
///           adalah Node penuh: seed, jenis, Hub, dan klaim sama.
///         - tokenURI selalu baseURI + tokenId (reveal instan).
contract ContextgraphNodesV3 is ERC721, Ownable {
    using Strings for uint256;

    uint256 public constant MAX_PER_GRAPH = 10;
    uint256 public constant DAY = 86_400;
    uint256 public constant SEAL_OFFSET = 32_400; // 09:00 UTC
    uint256 public constant ISOLATED_THRESHOLD = 25;
    uint256 public constant NETWORKED_THRESHOLD = 100;

    uint256 public constant TIER1_PRICE = 200_000_000_000_000; // ke-2..5 = 0,0002 BNB
    uint256 public constant TIER2_PRICE = 400_000_000_000_000; // ke-6..10 = 0,0004 BNB

    IERC721 public constant AGENT_ID =
        IERC721(0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F);

    /// @notice Kontrak Contextgraph Pass untuk jalur 2; bisa diganti
    ///         owner lewat setPassAddress (mis. bila Pass di-redeploy).
    IERC721 public passContract;

    /// @notice Token $CTX untuk jalur bakar; alamat bakar standar.
    IERC20 public immutable ctxToken;
    address public constant BURN_ADDRESS =
        0x000000000000000000000000000000000000dEaD;
    uint256 public constant MAX_BURN_PER_GRAPH = 5;

    /// @notice Harga bakar per Node ekstra, dalam wei CTX (18 desimal).
    uint256 public burnPrice = 50_000 * 10 ** 18;
    uint256 public totalBurned;
    mapping(uint256 => mapping(address => uint256)) public burnOf;

    bool public mintOpen; // false saat deploy
    bool public genesisOpen; // false saat deploy
    uint256 public genesisStart; // % DAY == 32400 (09:00 UTC)
    string public baseTokenURI;

    uint256 public totalNodes;

    mapping(uint256 => uint256) public nodesInGraph; // graph => total node
    mapping(uint256 => uint256) public participantsOf; // graph => peserta unik
    mapping(uint256 => mapping(address => uint256)) public nodesOf; // graph => wallet => jumlah
    mapping(uint256 => uint256) public graphOf; // tokenId => graph
    mapping(uint256 => uint256) public seedOf; // tokenId => seed
    mapping(uint256 => uint256) public kindOf; // tokenId => jenis (seed % 3)
    mapping(uint256 => bool) public hubOf; // tokenId => Hub
    mapping(uint256 => address) public minterOf; // tokenId => pencetak

    event Minted(address indexed wallet, uint256 tokenId, uint256 graph, bool free);
    event BurnDrawn(address indexed wallet, uint256 tokenId, uint256 graph, uint256 amount);
    event BurnPriceUpdated(uint256 burnPrice);
    event GenesisOpened(uint256 genesisStart);
    event MintOpenUpdated(bool open);
    event PassAddressUpdated(address passContract);
    event BaseURIChanged(string baseURI);
    event Withdrawn(address indexed to, uint256 amount);

    error MintNotOpen();
    error GenesisNotOpen();
    error GenesisAlreadyOpen();
    error GenesisStartNotAligned();
    error NotEligible();
    error ContractCallsNotAllowed();
    error ExceedsGraphCap();
    error WrongPayment();
    error FreeAlreadyUsed();
    error FirstMustBeFree();
    error WrongAnswer();
    error NothingToWithdraw();
    error TransferFailed();
    error UnknownToken();
    error QuotaNotReached();
    error BurnCapReached();
    error BurnTransferFailed();

    constructor(
        address initialOwner,
        string memory initialBaseURI,
        address passAddress,
        address ctxTokenAddress
    ) ERC721("Contextgraph Nodes", "NODE") Ownable(initialOwner) {
        baseTokenURI = initialBaseURI;
        passContract = IERC721(passAddress);
        ctxToken = IERC20(ctxTokenAddress);
    }

    function setPassAddress(address passAddress) external onlyOwner {
        passContract = IERC721(passAddress);
        emit PassAddressUpdated(passAddress);
    }

    /// @notice Menetapkan awal Graph 1. `start` wajib sejajar
    ///         09:00 UTC (start % 86400 == 32400) agar semua Graph
    ///         tersegel pukul 09:00 UTC (16:00 WIB).
    function openGenesis(uint256 start) external onlyOwner {
        if (genesisOpen) revert GenesisAlreadyOpen();
        if (start % DAY != SEAL_OFFSET) revert GenesisStartNotAligned();
        genesisOpen = true;
        genesisStart = start;
        emit GenesisOpened(start);
    }

    function setMintOpen(bool open) external onlyOwner {
        mintOpen = open;
        emit MintOpenUpdated(open);
    }

    /// @notice Nomor Graph yang sedang berjalan; 0 sebelum genesis
    ///         atau sebelum genesisStart.
    function currentGraph() public view returns (uint256) {
        if (!genesisOpen || block.timestamp < genesisStart) return 0;
        return 1 + (block.timestamp - genesisStart) / DAY;
    }

    function graphStart(uint256 graph) public view returns (uint256) {
        if (graph == 0 || !genesisOpen) return 0;
        return genesisStart + (graph - 1) * DAY;
    }

    function graphEnd(uint256 graph) public view returns (uint256) {
        if (graph == 0 || !genesisOpen) return 0;
        return genesisStart + graph * DAY;
    }

    /// @notice Graph tersegel bila jendelanya sudah lewat.
    function isSealed(uint256 graph) public view returns (bool) {
        if (graph == 0 || !genesisOpen) return false;
        return block.timestamp >= graphEnd(graph);
    }

    /// @notice Verdict kolektif Graph: 0 Pending, 1 Isolated,
    ///         2 Linked, 3 Networked. Ditentukan peserta unik.
    function verdictOf(uint256 graph) public view returns (uint256) {
        if (!isSealed(graph)) return 0;
        uint256 p = participantsOf[graph];
        if (p < ISOLATED_THRESHOLD) return 1;
        if (p <= NETWORKED_THRESHOLD) return 2;
        return 3;
    }

    /// @notice Hub: kelas langka per Node, seed % 1000 >= 970.
    function isHub(uint256 tokenId) public view returns (bool) {
        if (graphOf[tokenId] == 0) revert UnknownToken();
        return hubOf[tokenId];
    }

    function holdsAgentId(address account) public view returns (bool) {
        if (account == address(0)) return false;
        return AGENT_ID.balanceOf(account) > 0;
    }

    /// @notice Jalur 2: memegang minimal satu Contextgraph Pass.
    function holdsPass(address account) public view returns (bool) {
        if (account == address(0)) return false;
        if (address(passContract) == address(0)) return false;
        return passContract.balanceOf(account) > 0;
    }

    /// @notice Harga Node berikutnya untuk `account` pada Graph
    ///         berjalan: 0 untuk yang pertama (jalur gratis), lalu
    ///         bertingkat. Sama untuk kedua jalur.
    function priceFor(address account) public view returns (uint256) {
        uint256 count = nodesOf[currentGraph()][account];
        if (count == 0) return 0;
        if (count <= 4) return TIER1_PRICE;
        return TIER2_PRICE;
    }

    /// @notice Soal hitung sederhana unik per wallet: (a, b, op)
    ///         op 0 = a + b, op 1 = a - b, op 2 = a * b.
    function questionFor(
        address account
    ) public pure returns (uint256 a, uint256 b, uint256 op) {
        uint256 h = uint256(keccak256(abi.encodePacked(account, "CONTEXTGRAPH-Q")));
        op = (h >> 16) % 3;
        if (op == 0) {
            a = 10 + (h % 90);
            b = 10 + ((h >> 8) % 90);
        } else if (op == 1) {
            a = 20 + (h % 80);
            b = 10 + ((h >> 8) % (a - 9));
        } else {
            a = 3 + (h % 10);
            b = 3 + ((h >> 8) % 10);
        }
    }

    function answerFor(address account) public pure returns (uint256) {
        (uint256 a, uint256 b, uint256 op) = questionFor(account);
        if (op == 0) return a + b;
        if (op == 1) return a - b;
        return a * b;
    }

    function _requireMintReady() internal view returns (uint256 graph) {
        if (tx.origin != msg.sender) revert ContractCallsNotAllowed();
        if (!mintOpen) revert MintNotOpen();
        graph = currentGraph();
        if (graph == 0) revert GenesisNotOpen();
    }

    /// @notice Node pertama per Graph GRATIS (jalur agen).
    function mintFree(uint256 answer) external {
        uint256 graph = _requireMintReady();
        if (!holdsAgentId(msg.sender)) revert NotEligible();
        if (nodesOf[graph][msg.sender] != 0) revert FreeAlreadyUsed();
        if (answer != answerFor(msg.sender)) revert WrongAnswer();
        _mint(msg.sender, graph, true);
    }

    /// @notice Node berbayar bertingkat (ke-2..10, jalur agen).
    function mintPaid() external payable {
        uint256 graph = _requireMintReady();
        if (!holdsAgentId(msg.sender)) revert NotEligible();
        _mintPaid(graph);
    }

    /// @notice Node pertama per Graph GRATIS (jalur Pass, tanpa soal).
    function mintFreePass() external {
        uint256 graph = _requireMintReady();
        if (!holdsPass(msg.sender)) revert NotEligible();
        if (nodesOf[graph][msg.sender] != 0) revert FreeAlreadyUsed();
        _mint(msg.sender, graph, true);
    }

    /// @notice Node berbayar bertingkat (ke-2..10, jalur Pass).
    function mintPaidPass() external payable {
        uint256 graph = _requireMintReady();
        if (!holdsPass(msg.sender)) revert NotEligible();
        _mintPaid(graph);
    }

    /// @notice Tetapkan harga bakar (wei CTX). Hanya owner.
    function setBurnPrice(uint256 price) external onlyOwner {
        burnPrice = price;
        emit BurnPriceUpdated(price);
    }

    /// @notice Node ekstra lewat bakar $CTX (jalur agen, dengan soal).
    function mintBurn(uint256 answer) external {
        uint256 graph = _requireMintReady();
        if (!holdsAgentId(msg.sender)) revert NotEligible();
        if (answer != answerFor(msg.sender)) revert WrongAnswer();
        _mintBurn(graph);
    }

    /// @notice Node ekstra lewat bakar $CTX (jalur Pass, tanpa soal).
    function mintBurnPass() external {
        uint256 graph = _requireMintReady();
        if (!holdsPass(msg.sender)) revert NotEligible();
        _mintBurn(graph);
    }

    function _mintBurn(uint256 graph) internal {
        if (nodesOf[graph][msg.sender] < MAX_PER_GRAPH) revert QuotaNotReached();
        if (burnOf[graph][msg.sender] >= MAX_BURN_PER_GRAPH) revert BurnCapReached();
        uint256 price = burnPrice;
        if (price > 0) {
            bool ok = ctxToken.transferFrom(msg.sender, BURN_ADDRESS, price);
            if (!ok) revert BurnTransferFailed();
            totalBurned += price;
        }
        burnOf[graph][msg.sender] += 1;
        _mint(msg.sender, graph, false);
        emit BurnDrawn(msg.sender, totalNodes, graph, price);
    }

    function _mintPaid(uint256 graph) internal {
        uint256 count = nodesOf[graph][msg.sender];
        if (count == 0) revert FirstMustBeFree();
        if (count >= MAX_PER_GRAPH) revert ExceedsGraphCap();
        if (msg.value != priceFor(msg.sender)) revert WrongPayment();
        (bool ok, ) = payable(owner()).call{value: msg.value}("");
        if (!ok) revert TransferFailed();
        _mint(msg.sender, graph, false);
    }

    function _mint(address wallet, uint256 graph, bool free) internal {
        uint256 tokenId = ++totalNodes;
        nodesInGraph[graph] += 1;
        if (nodesOf[graph][wallet] == 0) {
            participantsOf[graph] += 1;
        }
        nodesOf[graph][wallet] += 1;
        uint256 seed = uint256(
            keccak256(abi.encodePacked(address(this), tokenId, wallet))
        );
        graphOf[tokenId] = graph;
        seedOf[tokenId] = seed;
        kindOf[tokenId] = seed % 3;
        hubOf[tokenId] = seed % 1000 >= 970;
        minterOf[tokenId] = wallet;
        _safeMint(wallet, tokenId);
        emit Minted(wallet, tokenId, graph, free);
    }

    function setBaseURI(string calldata uri) external onlyOwner {
        baseTokenURI = uri;
        emit BaseURIChanged(uri);
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        if (graphOf[tokenId] == 0) revert UnknownToken();
        return string(abi.encodePacked(baseTokenURI, tokenId.toString()));
    }

    /// @notice Stub darurat owner; saldo kontrak normal selalu 0.
    function withdraw() external onlyOwner {
        uint256 bal = address(this).balance;
        if (bal == 0) revert NothingToWithdraw();
        (bool ok, ) = payable(owner()).call{value: bal}("");
        if (!ok) revert TransferFailed();
        emit Withdrawn(owner(), bal);
    }
}
