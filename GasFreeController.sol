// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
}

interface IGasFreeWallet {
    function initialize(address owner) external;
    function approveToken(address token) external;
}

contract GasFreeController is EIP712, Ownable, ReentrancyGuard, Pausable {
    struct ServiceProvider {
        address admin;
        address signer;
        address cfo;
        bool active;
    }

    bytes32 private constant PERMIT_TRANSFER_TYPEHASH = keccak256(
        "PermitTransfer(address token,address serviceProvider,address user,address receiver,uint256 value,uint256 maxFee,uint256 deadline,uint256 version,uint256 nonce)"
    );

    // State
    uint8 public transferPermission;
    address public serviceProviderManager;
    address public transactionManager;
    bytes public walletBytecode; // GasFreeWallet creation bytecode

    mapping(address => ServiceProvider) private _providers;
    mapping(address => bool) private _signers;
    mapping(address => uint256) public nonces;
    mapping(address => bool) public isTokenSupported;
    mapping(address => uint256) public tokenFees;
    mapping(address => uint256) public activateFees;
    mapping(address => bool) public deployedGasFrees;
    mapping(uint256 => bool) private _versions;

    // Events
    event TransferPermissionUpdated(uint8 state);
    event ServiceProviderAdded(address admin, address signer, address cfo);
    event ServiceProviderRemoved(address admin);
    event ServiceProviderManagerUpdated(address manager);
    event TransactionManagerUpdated(address manager);
    event TokenSupported(address token, bool supported);
    event FeeUpdated(address token, uint256 fee);
    event ActivateFeeUpdated(address token, uint256 fee);
    event GasFreeDeployed(address user, address wallet);
    event GasFreeTransfer(address indexed token, address indexed user, address receiver, uint256 value, uint256 fee, uint256 nonce);

    // Errors
    error InvalidSigner();
    error ExpiredSignature();
    error ExceedMaxFee();
    error InvalidAccountNonce();

    constructor() EIP712("GasFreeController", "V1.0.0") Ownable(msg.sender) {
        _versions[1] = true;
    }

    // ── Admin ──────────────────────────────────────────────────
    modifier onlyAdmin() {
        require(msg.sender == owner() || msg.sender == transactionManager, "permission denied : not admin or transaction manager");
        _;
    }

    function setTransferPermission(uint8 s) external onlyAdmin { transferPermission = s; }
    function setServiceProviderManager(address m) external onlyAdmin { serviceProviderManager = m; }
    function setTransactionManager(address m) external onlyAdmin { transactionManager = m; }
    function setTokenSupported(address t, bool s) external onlyAdmin { isTokenSupported[t] = s; }
    function updateFee(address t, uint256 f) external onlyAdmin { tokenFees[t] = f; }
    function updateActivateFee(address t, uint256 f) external onlyAdmin { activateFees[t] = f; }
    function setWalletBytecode(bytes calldata bc) external onlyAdmin { walletBytecode = bc; }
    function pause() external onlyAdmin { _pause(); }
    function unpause() external onlyAdmin { _unpause(); }

    // ── Provider management ────────────────────────────────────
    function addServiceProvider(address admin, address signer, address cfo) external {
        require(msg.sender == serviceProviderManager || msg.sender == owner(), "not manager");
        _providers[admin] = ServiceProvider(admin, signer, cfo, true);
        _signers[signer] = true;
    }

    function removeServiceProvider(address admin) external {
        require(msg.sender == serviceProviderManager || msg.sender == owner(), "not manager");
        _signers[_providers[admin].signer] = false;
        delete _providers[admin];
    }

    function updateServiceProviderCfo(address cfo) external {
        require(_providers[msg.sender].active, "not provider");
        _providers[msg.sender].cfo = cfo;
    }

    function updateServiceProviderSigner(address s) external {
        require(_providers[msg.sender].active, "not provider");
        _signers[_providers[msg.sender].signer] = false;
        _providers[msg.sender].signer = s;
        _signers[s] = true;
    }

    // ── Views ──────────────────────────────────────────────────
    function isServiceProviderAdmin(address a) external view returns (bool) { return _providers[a].active; }
    function isSignerSupported(address s) external view returns (bool) { return _signers[s]; }
    function isVersionSupported(uint256 v) external view returns (bool) { return _versions[v]; }
    function getServiceProvider(address a) external view returns (address, address, address) { return (_providers[a].admin, _providers[a].signer, _providers[a].cfo); }
    function getServiceProviderCfo(address a) external view returns (address) { return _providers[a].cfo; }

    // ── GasFree address (CREATE2) ──────────────────────────────
    function getGasFreeAddress(address user) public view returns (address) {
        bytes32 salt = bytes32(uint256(uint160(user)));
        bytes32 hash = keccak256(abi.encodePacked(
            bytes1(0x41),
            address(this),
            salt,
            keccak256(walletBytecode)
        ));
        return address(uint160(uint256(hash)));
    }

    function deployGasFree(address user) public returns (address wallet) {
        bytes32 salt = bytes32(uint256(uint160(user)));
        bytes memory bc = walletBytecode;
        assembly {
            wallet := create2(0, add(bc, 0x20), mload(bc), salt)
        }
        require(wallet != address(0), "deploy failed");
        IGasFreeWallet(wallet).initialize(user);
        deployedGasFrees[wallet] = true;
        emit GasFreeDeployed(user, wallet);
    }

    function _deployAndApprove(address user, address token) private returns (address wallet) {
        wallet = deployGasFree(user);
        IGasFreeWallet(wallet).approveToken(token);
    }

    // ── EIP-712 ────────────────────────────────────────────────
    function getMessageHashForTransfer(
        address token, address sp, address user, address receiver,
        uint256 value, uint256 maxFee, uint256 deadline, uint256 version, uint256 nonce_
    ) public view returns (bytes32) {
        return _hashTypedDataV4(keccak256(abi.encode(
            PERMIT_TRANSFER_TYPEHASH, token, sp, user, receiver, value, maxFee, deadline, version, nonce_
        )));
    }

    // ── Core: permitTransfer ───────────────────────────────────
    function permitTransfer(
        address token, address user, address receiver,
        uint256 value, uint256 maxFee, uint256 deadline,
        uint256 version, uint256 nonce_, bytes memory sig
    ) external nonReentrant whenNotPaused {
        _checkPermit(token, user, deadline, version, nonce_);
        address spAdmin = _resolveProvider(msg.sender);
        _checkSig(token, spAdmin, user, receiver, value, maxFee, deadline, version, nonce_, sig);
        _execute(token, user, receiver, value, maxFee, spAdmin, nonce_);
    }

    function _checkPermit(address token, address user, uint256 deadline, uint256 version, uint256 nonce_) private view {
        if (transferPermission == 0) revert("transfers closed");
        if (transferPermission == 1) require(_signers[msg.sender], "service providers have no permission");
        if (block.timestamp > deadline) revert ExpiredSignature();
        require(_versions[version], "bad version");
        require(isTokenSupported[token], "bad token");
        if (nonce_ != nonces[user]) revert InvalidAccountNonce();
    }

    function _resolveProvider(address signer) private view returns (address) {
        // signer == admin case (provider registered with admin=signer)
        if (_providers[signer].active && _providers[signer].signer == signer) return signer;
        revert("signer not registered");
    }

    function _checkSig(
        address token, address spAdmin, address user, address receiver,
        uint256 value, uint256 maxFee, uint256 deadline, uint256 version, uint256 nonce_, bytes memory sig
    ) private view {
        bytes32 h = keccak256(abi.encode(
            PERMIT_TRANSFER_TYPEHASH, token, spAdmin, user, receiver, value, maxFee, deadline, version, nonce_
        ));
        if (ECDSA.recover(_hashTypedDataV4(h), sig) != user) revert InvalidSigner();
    }

    function _execute(
        address token, address user, address receiver,
        uint256 value, uint256 maxFee, address spAdmin, uint256 nonce_
    ) private {
        address wallet = getGasFreeAddress(user);
        uint256 fee = tokenFees[token];

        if (!deployedGasFrees[wallet]) {
            fee += activateFees[token];
            wallet = _deployAndApprove(user, token);
        } else if (IERC20(token).allowance(wallet, address(this)) < value + fee) {
            // Auto-approve for new tokens on existing wallets
            IGasFreeWallet(wallet).approveToken(token);
        }
        if (fee > maxFee) revert ExceedMaxFee();

        nonces[user] = nonce_ + 1;
        IERC20(token).transferFrom(wallet, receiver, value);
        if (fee > 0) {
            IERC20(token).transferFrom(wallet, _providers[spAdmin].cfo, fee);
        }
        emit GasFreeTransfer(token, user, receiver, value, fee, nonce_);
    }
}
