//! Shared read-only client for the Open AI Licensing Registry.
//!
//! The crate exposes:
//! - the hand-written `sol!` ABI mirrors and deployment descriptor loader used by
//!   the `registry-cli` and `registry-tui` binaries,
//! - endpoint validation helpers (`check_endpoint`, `resolve_rpc`),
//! - the read-only `registry-tui` terminal UI ([`tui::run`]).
//!
//! Deployment descriptors are read from `deployments/<chainId>.json`, as written
//! by `forge script script/Deploy.s.sol`.

use std::path::Path;

use alloy_primitives::Address;
use alloy_provider::Provider;
use alloy_sol_types::sol;
use anyhow::{anyhow, bail, Context, Result};
use serde::Deserialize;

pub mod tui;

sol! {
    struct Work {
        address claimant;
        bytes32 contentHash;
        string metadataURI;
        bytes32 verificationUid;
        uint8 status;
        uint64 claimedAt;
        uint64 verifiedAt;
        uint64 terminatedAt;
    }

    struct Grant {
        uint256 workId;
        bytes32 worksRoot;
        address grantor;
        address beneficiary;
        bytes32 deedHash;
        bytes32 scopeHash;
        uint64 validFrom;
        uint64 validTo;
        uint64 mintedAt;
        uint64 revokedAt;
        bool transferable;
        bool exclusive;
        uint8 status;
        uint256 supersededBy;
    }

    struct Offer {
        address grantor;
        address beneficiary;
        address token;
        uint256 workId;
        bytes32 worksRoot;
        bytes32 deedHash;
        bytes32 scopeHash;
        uint64 licenseValidFrom;
        uint64 licenseValidTo;
        uint64 offerExpiresAt;
        uint256 price;
        bool transferable;
        bool exclusive;
        uint8 status;
        address acceptedBy;
        uint256 acceptedGrantTokenId;
    }

    struct Manifest {
        address operator;
        bytes32 manifestHash;
        string manifestURI;
        bytes32 coverageUid;
        uint64 publishedAt;
        bool active;
    }

    #[sol(rpc)]
    interface IWorkRegistry {
        function getWork(uint256 workId) external view returns (Work memory);
        function totalClaims() external view returns (uint256);
    }

    #[sol(rpc)]
    interface ILicenseRegistry {
        function grantOf(uint256 tokenId) external view returns (Grant memory);
        function isActive(uint256 tokenId) external view returns (bool);
        function exists(uint256 tokenId) external view returns (bool);
        function ownerOf(uint256 tokenId) external view returns (address);
        function isAuthorizedUser(uint256 tokenId, address who) external view returns (bool);
        function offerOf(uint256 offerId) external view returns (Offer memory);
        function totalGrants() external view returns (uint256);
        function totalOffers() external view returns (uint256);
    }

    #[sol(rpc)]
    interface IModelRegistry {
        function getManifest(uint256 manifestId) external view returns (Manifest memory);
        function linkedLicenses(uint256 manifestId) external view returns (uint256[]);
        function isCoverageValid(uint256 manifestId) external view returns (bool);
        function totalManifests() external view returns (uint256);
    }
}

pub const WORK_STATUS: [&str; 5] = ["None", "Claimed", "Verified", "Disputed", "Voided"];
pub const GRANT_STATUS: [&str; 6] = [
    "None",
    "Active",
    "Revoked",
    "Disputed",
    "Voided",
    "Superseded",
];
pub const OFFER_STATUS: [&str; 4] = ["None", "Open", "Accepted", "Cancelled"];

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Deployment {
    pub chain_id: u64,
    #[serde(default)]
    #[allow(dead_code)]
    pub payment_token: String,
    pub work_registry: String,
    pub license_registry: String,
    pub model_registry: String,
}

#[derive(Debug, Clone, Copy)]
pub struct Contracts {
    pub work: Address,
    pub license: Address,
    pub model: Address,
}

impl Deployment {
    pub fn contracts(&self) -> Result<Contracts> {
        let parse = |s: &str, name: &str| -> Result<Address> {
            s.parse::<Address>()
                .map_err(|e| anyhow!("invalid {name} address '{s}': {e}"))
        };
        Ok(Contracts {
            work: parse(&self.work_registry, "workRegistry")?,
            license: parse(&self.license_registry, "licenseRegistry")?,
            model: parse(&self.model_registry, "modelRegistry")?,
        })
    }
}

pub fn load_deployment(dir: &Path, chain_id: u64) -> Result<Deployment> {
    let path = dir.join(format!("{chain_id}.json"));
    let text = std::fs::read_to_string(&path)
        .with_context(|| format!("no deployment file at {}", path.display()))?;
    let dep: Deployment = serde_json::from_str(&text)
        .with_context(|| format!("invalid deployment JSON at {}", path.display()))?;
    if dep.chain_id != chain_id {
        bail!(
            "deployment file reports chainId {} but {} was requested",
            dep.chain_id,
            chain_id
        );
    }
    Ok(dep)
}

pub fn status_name<'a>(names: &'a [&'a str], status: u8) -> &'a str {
    names.get(status as usize).copied().unwrap_or("Unknown")
}

pub fn resolve_rpc(rpc_url: Option<String>, chain_id: u64) -> Result<String> {
    match rpc_url {
        Some(u) if !u.is_empty() => Ok(u),
        _ if chain_id == 31337 => Ok("http://127.0.0.1:8545".to_string()),
        _ => bail!("pass --rpc-url or set RPC_URL to an RPC endpoint for this chain"),
    }
}

/// Verifies the RPC endpoint really serves `chain_id` and that the registry
/// addresses hold contract code before any read is reported as fact.
pub async fn check_endpoint<P: Provider>(
    provider: &P,
    chain_id: u64,
    contracts: &[(&str, Address)],
) -> Result<()> {
    let actual = provider
        .get_chain_id()
        .await
        .context("eth_chainId RPC call failed")?;
    if actual != chain_id {
        bail!("RPC endpoint is on chain {actual}, but chainId {chain_id} was requested");
    }
    for (name, address) in contracts {
        let code = provider
            .get_code_at(*address)
            .await
            .with_context(|| format!("eth_getCode failed for {name} at {address}"))?;
        if code.is_empty() {
            bail!(
                "no contract code at {name} address {address} on chain {chain_id} (wrong deployment file?)"
            );
        }
    }
    Ok(())
}
