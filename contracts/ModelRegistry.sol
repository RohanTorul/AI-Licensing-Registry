// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {LicenseRegistry} from "./LicenseRegistry.sol";
import {Time} from "./libraries/Time.sol";

/// @title ModelRegistry
/// @notice A model operator publishes a manifest (hash of signed canonical JSON
///         describing the model and its declared licenses) and declares which
///         license tokens it holds. An auditor attests coverage off-chain and
///         anchors the attestation UID here.
contract ModelRegistry is AccessControl {
    bytes32 public constant AUDITOR_ROLE = keccak256("AUDITOR_ROLE");

    /// @notice Upper bound on declared licences per manifest so the validation /
    ///         coverage / cleanup loops are always bounded in gas.
    uint256 public constant MAX_DECLARED_LICENSES = 64;

    error ZeroHash();
    error ZeroAddress();
    error UnknownManifest(uint256 manifestId);
    error NotOperator(uint256 manifestId, address caller);
    error LicenseNotHeld(uint256 licenseTokenId, address caller);
    error AlreadyDeclared(uint256 manifestId, uint256 licenseTokenId);
    error LicenseNotDeclared(uint256 manifestId, uint256 licenseTokenId);
    error DeclarationNotLive(uint256 manifestId, uint256 licenseTokenId);
    error ManifestInactive(uint256 manifestId);
    error NoLicensesDeclared(uint256 manifestId);
    error TooManyDeclaredLicenses(uint256 requested, uint256 maximum);

    event ManifestPublished(
        uint256 indexed manifestId, address indexed operator, bytes32 manifestHash, string manifestURI
    );
    event ManifestUpdated(uint256 indexed manifestId, bytes32 manifestHash, string manifestURI);
    event ManifestDeactivated(uint256 indexed manifestId);
    event LicenseDeclared(uint256 indexed manifestId, uint256 indexed licenseTokenId);
    event LicensesCleared(uint256 indexed manifestId);
    event LicenseUndeclared(uint256 indexed manifestId, uint256 indexed licenseTokenId);
    event CoverageAttested(uint256 indexed manifestId, bytes32 attestationUid);
    event CoverageCleared(uint256 indexed manifestId);

    struct Manifest {
        address operator;
        bytes32 manifestHash;
        string manifestURI;
        bytes32 coverageUid; // EAS attestation from the auditor
        uint64 publishedAt;
        bool active;
    }

    LicenseRegistry public immutable licenseRegistry;

    uint256 private _nextId;
    mapping(uint256 => Manifest) private _manifests;
    mapping(uint256 => uint256[]) private _linkedLicenses;
    mapping(uint256 => mapping(uint256 => bool)) private _isLinked;

    constructor(address admin, LicenseRegistry licenseRegistry_) {
        if (admin == address(0)) revert ZeroAddress();
        if (address(licenseRegistry_) == address(0)) revert ZeroAddress();
        licenseRegistry = licenseRegistry_;
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(AUDITOR_ROLE, admin);
    }

    // ---------------------------------------------------------------------
    // Operator actions
    // ---------------------------------------------------------------------

    function publish(bytes32 manifestHash, string calldata manifestURI) external returns (uint256 manifestId) {
        if (manifestHash == bytes32(0)) revert ZeroHash();

        manifestId = ++_nextId;
        _manifests[manifestId] = Manifest({
            operator: msg.sender,
            manifestHash: manifestHash,
            manifestURI: manifestURI,
            coverageUid: bytes32(0),
            publishedAt: Time.nowTs(),
            active: true
        });

        emit ManifestPublished(manifestId, msg.sender, manifestHash, manifestURI);
    }

    function update(uint256 manifestId, bytes32 manifestHash, string calldata manifestURI) external {
        Manifest storage m = _manifest(manifestId);
        if (msg.sender != m.operator) revert NotOperator(manifestId, msg.sender);
        if (!m.active) revert ManifestInactive(manifestId);
        if (manifestHash == bytes32(0)) revert ZeroHash();

        m.manifestHash = manifestHash;
        m.manifestURI = manifestURI;
        // A material manifest change invalidates any previous coverage opinion AND
        // the license declarations it covered; the operator must re-declare.
        if (m.coverageUid != bytes32(0)) {
            m.coverageUid = bytes32(0);
            emit CoverageCleared(manifestId);
        }
        _clearLicenses(manifestId);
        emit ManifestUpdated(manifestId, manifestHash, manifestURI);
    }

    function deactivate(uint256 manifestId) external {
        Manifest storage m = _manifest(manifestId);
        if (msg.sender != m.operator) revert NotOperator(manifestId, msg.sender);
        if (!m.active) revert ManifestInactive(manifestId);
        m.active = false;
        // Deactivation is terminal: clear stale coverage and declarations so raw
        // getters cannot expose stale coverage alongside inactive=true.
        if (m.coverageUid != bytes32(0)) {
            m.coverageUid = bytes32(0);
            emit CoverageCleared(manifestId);
        }
        _clearLicenses(manifestId);
        emit ManifestDeactivated(manifestId);
    }

    /// @notice Declare license tokens the operator currently holds or rents.
    /// @dev    Validates live holders at declaration time. Coverage is later
    ///         attested by the auditor after off-chain dataset review.
    function declareLicenses(uint256 manifestId, uint256[] calldata licenseTokenIds) external {
        Manifest storage m = _manifest(manifestId);
        if (msg.sender != m.operator) revert NotOperator(manifestId, msg.sender);
        if (!m.active) revert ManifestInactive(manifestId);
        // An empty declaration call does not change the declared set, so it must not
        // silently clear existing coverage.
        if (licenseTokenIds.length == 0) return;

        for (uint256 i = 0; i < licenseTokenIds.length; ++i) {
            uint256 tokenId = licenseTokenIds[i];
            if (_isLinked[manifestId][tokenId]) {
                // Bounded by the caller-supplied array; per-token error is intentional.
                // forge-lint: disable-next-line(require-revert-in-loop)
                revert AlreadyDeclared(manifestId, tokenId);
            }
            // External view call per token is deliberate: each declaration is validated
            // against LicenseRegistry before it is stored.
            // forge-lint: disable-next-line(calls-loop)
            if (!licenseRegistry.isAuthorizedUser(tokenId, msg.sender)) {
                // forge-lint: disable-next-line(require-revert-in-loop)
                revert LicenseNotHeld(tokenId, msg.sender);
            }
            // Cap is enforced per accepted new declaration (after duplicate/holder checks)
            // so a duplicate at the cap reports AlreadyDeclared, not the cap error.
            if (_linkedLicenses[manifestId].length >= MAX_DECLARED_LICENSES) {
                // forge-lint: disable-next-line(require-revert-in-loop)
                revert TooManyDeclaredLicenses(_linkedLicenses[manifestId].length + 1, MAX_DECLARED_LICENSES);
            }
            _isLinked[manifestId][tokenId] = true;
            _linkedLicenses[manifestId].push(tokenId);
            emit LicenseDeclared(manifestId, tokenId);
        }
        // Changing the declared set invalidates any existing coverage opinion.
        if (m.coverageUid != bytes32(0)) {
            m.coverageUid = bytes32(0);
            emit CoverageCleared(manifestId);
        }
    }

    /// @notice Withdraw a previously declared license token from a manifest.
    /// @dev    Changing the declared set invalidates any existing coverage opinion.
    function unlinkLicense(uint256 manifestId, uint256 licenseTokenId) external {
        Manifest storage m = _manifest(manifestId);
        if (msg.sender != m.operator) revert NotOperator(manifestId, msg.sender);
        if (!m.active) revert ManifestInactive(manifestId);
        if (!_isLinked[manifestId][licenseTokenId]) {
            revert LicenseNotDeclared(manifestId, licenseTokenId);
        }

        uint256[] storage tokens = _linkedLicenses[manifestId];
        uint256 len = tokens.length;
        for (uint256 i = 0; i < len; ++i) {
            if (tokens[i] == licenseTokenId) {
                tokens[i] = tokens[len - 1];
                tokens.pop();
                break;
            }
        }
        _isLinked[manifestId][licenseTokenId] = false;
        if (m.coverageUid != bytes32(0)) {
            m.coverageUid = bytes32(0);
            emit CoverageCleared(manifestId);
        }
        emit LicenseUndeclared(manifestId, licenseTokenId);
    }

    // ---------------------------------------------------------------------
    // Auditor actions
    // ---------------------------------------------------------------------

    /// @notice Anchor the off-chain `LicenseCoverage` attestation for a manifest.
    function attestCoverage(uint256 manifestId, bytes32 attestationUid) external onlyRole(AUDITOR_ROLE) {
        Manifest storage m = _manifest(manifestId);
        if (!m.active) revert ManifestInactive(manifestId);
        if (attestationUid == bytes32(0)) revert ZeroHash();
        // Coverage requires at least one declaration, and every declared license must be
        // live for the operator (in particular, a renter's declaration stops counting
        // once the ERC-4907 rental expires).
        uint256[] storage tokens = _linkedLicenses[manifestId];
        uint256 len = tokens.length;
        if (len == 0) revert NoLicensesDeclared(manifestId);
        for (uint256 i = 0; i < len; ++i) {
            // One liveness check per declared token (array is bounded by operator actions).
            // forge-lint: disable-next-line(calls-loop)
            if (!licenseRegistry.isAuthorizedUser(tokens[i], m.operator)) {
                // forge-lint: disable-next-line(require-revert-in-loop)
                revert DeclarationNotLive(manifestId, tokens[i]);
            }
        }
        m.coverageUid = attestationUid;
        emit CoverageAttested(manifestId, attestationUid);
    }

    /// @notice Revoke coverage (mapped to revoking the off-chain attestation too).
    function clearCoverage(uint256 manifestId) external onlyRole(AUDITOR_ROLE) {
        Manifest storage m = _manifest(manifestId);
        if (m.coverageUid == bytes32(0)) return;
        m.coverageUid = bytes32(0);
        emit CoverageCleared(manifestId);
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    function getManifest(uint256 manifestId) external view returns (Manifest memory) {
        return _manifest(manifestId);
    }

    function linkedLicenses(uint256 manifestId) external view returns (uint256[] memory) {
        _manifest(manifestId);
        return _linkedLicenses[manifestId];
    }

    /// @notice True when the token is declared for this manifest AND the operator
    ///         is currently authorized on it (holder or active renter, live grant).
    function isDeclarationLive(uint256 manifestId, uint256 licenseTokenId) external view returns (bool) {
        Manifest storage m = _manifest(manifestId);
        if (!m.active) return false;
        if (!_isLinked[manifestId][licenseTokenId]) return false;
        return licenseRegistry.isAuthorizedUser(licenseTokenId, m.operator);
    }

    /// @notice True when the manifest is active, has an anchored coverage opinion,
    ///         and every declared license token is currently live for the operator.
    /// @dev    Dynamic signal: revocations, expiries, work/root voids or a lapsed
    ///         rental make this false even though `coverageUid` remains anchored.
    function isCoverageValid(uint256 manifestId) external view returns (bool) {
        Manifest storage m = _manifest(manifestId);
        if (!m.active || m.coverageUid == bytes32(0)) return false;
        uint256[] storage tokens = _linkedLicenses[manifestId];
        uint256 len = tokens.length;
        if (len == 0) return false;
        for (uint256 i = 0; i < len; ++i) {
            // One view call per declared token (array is bounded by operator actions).
            // forge-lint: disable-next-line(calls-loop)
            if (!licenseRegistry.isAuthorizedUser(tokens[i], m.operator)) return false;
        }
        return true;
    }

    function totalManifests() external view returns (uint256) {
        return _nextId;
    }

    /// @dev Removes every declaration for a manifest and resets its dedupe flags.
    function _clearLicenses(uint256 manifestId) private {
        uint256[] storage tokens = _linkedLicenses[manifestId];
        uint256 len = tokens.length;
        for (uint256 i = 0; i < len; ++i) {
            _isLinked[manifestId][tokens[i]] = false;
        }
        if (len > 0) {
            delete _linkedLicenses[manifestId];
            emit LicensesCleared(manifestId);
        }
    }

    function _manifest(uint256 manifestId) private view returns (Manifest storage) {
        if (manifestId == 0 || manifestId > _nextId) revert UnknownManifest(manifestId);
        return _manifests[manifestId];
    }
}
