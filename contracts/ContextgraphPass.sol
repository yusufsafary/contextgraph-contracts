// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Strings.sol";

/// @title Contextgraph Pass (CPASS) - contextgraph.art
/// @notice Pass akses Contextgraph untuk wallet BNB biasa (tanpa
///         Binance Agentic Wallet / Agent ID):
///         - Supply TANPA BATAS, id berurutan mulai 1.
///         - Harga jual `price` (wei) ditetapkan owner dan bisa
///           diubah lewat setPrice. Saat peluncuran: 0,00123 BNB
///           (setara $0,8).
///         - Hasil penjualan diteruskan PENUH ke wallet proyek
///           (owner) dalam transaksi yang sama; bila penerusan
///           gagal, seluruh mint REVERT. Saldo kontrak selalu 0.
///         - Tanpa batas per wallet. Bisa dipindahtangankan.
///         - Kontrak lain (NodesV2) memeriksa balanceOf > 0
///           sebagai syarat jalur Pass.
///         - Penjualan TERTUTUP saat deploy (saleOpen = false);
///           owner membuka lewat setSaleOpen.
///         - tokenURI = baseURI + tokenId (reveal instan).
contract ContextgraphPass is ERC721, Ownable {
    using Strings for uint256;

    uint256 public price; // wei per Pass
    bool public saleOpen; // false saat deploy
    string public baseTokenURI;
    uint256 public totalMinted; // id terakhir = jumlah Pass beredar

    event PassMinted(address indexed wallet, uint256 tokenId, uint256 pricePaid);
    event PriceUpdated(uint256 newPrice);
    event SaleOpenUpdated(bool open);
    event BaseURIChanged(string baseURI);
    event Withdrawn(address indexed to, uint256 amount);

    error SaleNotOpen();
    error WrongPayment();
    error TransferFailed();
    error NothingToWithdraw();
    error UnknownToken();

    constructor(
        address initialOwner,
        string memory initialBaseURI,
        uint256 initialPrice
    ) ERC721("Contextgraph Pass", "CPASS") Ownable(initialOwner) {
        baseTokenURI = initialBaseURI;
        price = initialPrice;
    }

    /// @notice Beli satu Pass. Pembayaran harus PERSIS `price`;
    ///         hasil diteruskan instan ke owner dalam tx yang sama.
    function mint() external payable {
        if (!saleOpen) revert SaleNotOpen();
        if (msg.value != price) revert WrongPayment();
        (bool ok, ) = payable(owner()).call{value: msg.value}("");
        if (!ok) revert TransferFailed();
        uint256 tokenId = ++totalMinted;
        _safeMint(msg.sender, tokenId);
        emit PassMinted(msg.sender, tokenId, msg.value);
    }

    function setPrice(uint256 newPrice) external onlyOwner {
        price = newPrice;
        emit PriceUpdated(newPrice);
    }

    function setSaleOpen(bool open) external onlyOwner {
        saleOpen = open;
        emit SaleOpenUpdated(open);
    }

    function setBaseURI(string calldata uri) external onlyOwner {
        baseTokenURI = uri;
        emit BaseURIChanged(uri);
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        if (tokenId == 0 || tokenId > totalMinted) revert UnknownToken();
        return string(abi.encodePacked(baseTokenURI, tokenId.toString()));
    }

    /// @notice Stub darurat owner; saldo kontrak normal selalu 0
    ///         karena hasil penjualan diteruskan instan.
    function withdraw() external onlyOwner {
        uint256 bal = address(this).balance;
        if (bal == 0) revert NothingToWithdraw();
        (bool ok, ) = payable(owner()).call{value: bal}("");
        if (!ok) revert TransferFailed();
        emit Withdrawn(owner(), bal);
    }
}
