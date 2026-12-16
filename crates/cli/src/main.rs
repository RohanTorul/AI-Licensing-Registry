//! Read-only inspector and hashing helpers for the Open AI Licensing Registry.
//!
//!   registry-cli --rpc-url $RPC_URL grant 8453 1
//!   registry-cli --rpc-url $RPC_URL manifest 8453 1
//!   registry-cli hash deed "license text"
//!   registry-cli hash merkle 7 9
//!
//! Deployment descriptors are read from `deployments/<chainId>.json`, as written
//! by `forge script script/Deploy.s.sol`.

use std::path::{Path, PathBuf};

use ailr_encoding as enc;
use alloy::primitives::{Address, U256};
use alloy::providers::ProviderBuilder;
use alloy::sol;
use anyhow::{anyhow, bail, Context, Result};
use clap::{Parser, Subcommand};
use serde::Deserialize;

sol! {
    struct Work {
        address claimant;
        bytes32 contentHash;
        string metadataURI;
        bytes32 verificationUid;
        uint8 status;
        uint64 claimedAt;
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
    }

    #[sol(rpc)]
    interface ILicenseRegistry {
        function grantOf(uint256 tokenId) external view returns (Grant memory);
        function isActive(uint256 tokenId) external view returns (bool);
        function exists(uint256 tokenId) external view returns (bool);
        function ownerOf(uint256 tokenId) external view returns (address);
        function offerOf(uint256 offerId) external view returns (Offer memory);
    }

    #[sol(rpc)]
    interface IModelRegistry {
        function getManifest(uint256 manifestId) external view returns (Manifest memory);
        function linkedLicenses(uint256 manifestId) external view returns (uint256[]);
    }
}

const WORK_STATUS: [&str; 5] = ["None", "Claimed", "Verified", "Disputed", "Voided"];
const GRANT_STATUS: [&str; 6] = ["None", "Active", "Revoked", "Disputed", "Voided", "Superseded"];
const OFFER_STATUS: [&str; 4] = ["None", "Open", "Accepted", "Cancelled"];

#[derive(Parser)]
#[command(
    name = "registry-cli",
    version,
    about = "Read-only inspector and hashing helpers for the Open AI Licensing Registry"
)]
struct Cli {
    /// RPC endpoint (or set RPC_URL). Defaults to http://127.0.0.1:8545 on chain 31337.
    #[arg(long, env = "RPC_URL", global = true)]
    rpc_url: Option<String>,

    /// Directory containing <chainId>.json deployment descriptors.
    #[arg(long, default_value = "deployments", global = true)]
    deployments_dir: PathBuf,

    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Inspect a work claim
    Work { chain_id: u64, id: String },
    /// Inspect a license grant
    Grant { chain_id: u64, id: String },
    /// Inspect a standing offer
    Offer { chain_id: u64, id: String },
    /// Inspect a model manifest and the licenses it declares
    Manifest { chain_id: u64, id: String },
    /// Off-chain hashing helpers using the registry conventions
    #[command(subcommand)]
    Hash(HashCommand),
}

#[derive(Subcommand)]
enum HashCommand {
    /// keccak256 of the exact deed text (UTF-8)
    Deed { text: String },
    /// keccak256 of the canonical JSON of a scope file
    Scope { file: PathBuf },
    /// keccak256 of the canonical JSON of a manifest file
    Manifest { file: PathBuf },
    /// keccak256 of the canonical JSON of a usage-report file
    Report { file: PathBuf },
    /// Build a Merkle tree over work ids and print root + proofs as JSON
    Merkle { work_ids: Vec<String> },
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Deployment {
    chain_id: u64,
    #[allow(dead_code)]
    payment_token: String,
    work_registry: String,
    license_registry: String,
    model_registry: String,
}

struct Contracts {
    work: Address,
    license: Address,
    model: Address,
}

impl Deployment {
    fn contracts(&self) -> Result<Contracts> {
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

fn load_deployment(dir: &Path, chain_id: u64) -> Result<Deployment> {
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

fn parse_u256(input: &str) -> Result<U256> {
    let s = input.trim();
    let parsed = match s.strip_prefix("0x").or_else(|| s.strip_prefix("0X")) {
        Some(hex) => U256::from_str_radix(hex, 16),
        None => U256::from_str_radix(s, 10),
    };
    parsed.map_err(|e| anyhow!("invalid integer '{input}': {e}"))
}

fn line(label: &str, value: impl std::fmt::Display) {
    println!("  {:<16} {}", label, value);
}

fn status_name<'a>(names: &'a [&'a str], status: u8) -> &'a str {
    names.get(status as usize).copied().unwrap_or("Unknown")
}

fn read_json_file(path: &Path) -> Result<serde_json::Value> {
    let text = std::fs::read_to_string(path)
        .with_context(|| format!("cannot read {}", path.display()))?;
    serde_json::from_str(&text).with_context(|| format!("invalid JSON in {}", path.display()))
}

fn resolve_rpc(rpc_url: Option<String>, chain_id: u64) -> Result<String> {
    match rpc_url {
        Some(u) if !u.is_empty() => Ok(u),
        _ if chain_id == 31337 => Ok("http://127.0.0.1:8545".to_string()),
        _ => bail!("pass --rpc-url or set RPC_URL to an RPC endpoint for this chain"),
    }
}

async fn run_hash(cmd: HashCommand) -> Result<()> {
    match cmd {
        HashCommand::Deed { text } => println!("{}", enc::deed_hash(&text)),
        HashCommand::Scope { file } => {
            let v = read_json_file(&file)?;
            println!("{}", enc::scope_hash(&v)?);
        }
        HashCommand::Manifest { file } => {
            let v = read_json_file(&file)?;
            println!("{}", enc::manifest_hash(&v)?);
        }
        HashCommand::Report { file } => {
            let v = read_json_file(&file)?;
            println!("{}", enc::report_hash(&v)?);
        }
        HashCommand::Merkle { work_ids } => {
            let ids = work_ids
                .iter()
                .map(|s| parse_u256(s))
                .collect::<Result<Vec<U256>>>()?;
            let tree = enc::build_merkle_tree(&ids)?;
            let leaves: Vec<serde_json::Value> = tree
                .leaves
                .iter()
                .map(|leaf| {
                    serde_json::json!({
                        "workId": leaf.work_id.to_string(),
                        "leaf": leaf.leaf.to_string(),
                        "proof": leaf.proof.iter().map(|p| p.to_string()).collect::<Vec<_>>(),
                    })
                })
                .collect();
            let out = serde_json::json!({
                "root": tree.root.to_string(),
                "leaves": leaves,
            });
            println!("{}", serde_json::to_string_pretty(&out)?);
        }
    }
    Ok(())
}

#[tokio::main]
async fn main() {
    if let Err(err) = run().await {
        eprintln!("error: {err:#}");
        std::process::exit(1);
    }
}

async fn run() -> Result<()> {
    let cli = Cli::parse();
    let rpc_url = cli.rpc_url.clone();
    let dir = cli.deployments_dir.clone();

    match cli.command {
        Command::Hash(cmd) => run_hash(cmd).await,
        Command::Work { chain_id, id } => {
            show_work(rpc_url, dir, chain_id, parse_u256(&id)?).await
        }
        Command::Grant { chain_id, id } => {
            show_grant(rpc_url, dir, chain_id, parse_u256(&id)?).await
        }
        Command::Offer { chain_id, id } => {
            show_offer(rpc_url, dir, chain_id, parse_u256(&id)?).await
        }
        Command::Manifest { chain_id, id } => {
            show_manifest(rpc_url, dir, chain_id, parse_u256(&id)?).await
        }
    }
}

async fn show_work(rpc_url: Option<String>, dir: PathBuf, chain_id: u64, id: U256) -> Result<()> {
    let dep = load_deployment(&dir, chain_id)?;
    let c = dep.contracts()?;
    let provider = ProviderBuilder::new()
        .connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    let work = IWorkRegistry::new(c.work, &provider);
    let w = work
        .getWork(id)
        .call()
        .await
        .with_context(|| format!("getWork({id}) failed"))?;

    println!("chain {chain_id} · work #{id}");
    line("claimant", w.claimant);
    line(
        "status",
        format!("{} ({})", status_name(&WORK_STATUS, w.status), w.status),
    );
    line("contentHash", w.contentHash);
    line("metadataURI", w.metadataURI);
    line("attestationUid", w.verificationUid);
    line("claimedAt", w.claimedAt);
    Ok(())
}

async fn show_grant(
    rpc_url: Option<String>,
    dir: PathBuf,
    chain_id: u64,
    id: U256,
) -> Result<()> {
    let dep = load_deployment(&dir, chain_id)?;
    let c = dep.contracts()?;
    let provider = ProviderBuilder::new()
        .connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    let license = ILicenseRegistry::new(c.license, &provider);
    let g = license
        .grantOf(id)
        .call()
        .await
        .with_context(|| format!("grantOf({id}) failed"))?;

    if g.status == 0 {
        bail!("grant #{id} does not exist");
    }

    let exists = license.exists(id).call().await.unwrap_or(false);
    let holder = if exists {
        license
            .ownerOf(id)
            .call()
            .await
            .map(|a| a.to_string())
            .unwrap_or_else(|_| "(unknown)".to_string())
    } else {
        "(none)".to_string()
    };
    let active = license.isActive(id).call().await.unwrap_or(false);

    println!("chain {chain_id} · grant #{id}");
    line(
        "status",
        format!("{} ({})", status_name(&GRANT_STATUS, g.status), g.status),
    );
    line("holder", holder);
    line("grantor", g.grantor);
    line("beneficiary", g.beneficiary);
    line("active", active);
    line("transferable", g.transferable);
    line("exclusive", g.exclusive);
    line("workId", g.workId);
    line("worksRoot", g.worksRoot);
    line("deedHash", g.deedHash);
    line("scopeHash", g.scopeHash);
    line("validFrom", g.validFrom);
    line(
        "validTo",
        if g.validTo == 0 {
            "(perpetual)".to_string()
        } else {
            g.validTo.to_string()
        },
    );
    line(
        "supersededBy",
        if g.supersededBy.is_zero() {
            "(none)".to_string()
        } else {
            g.supersededBy.to_string()
        },
    );
    line("mintedAt", g.mintedAt);
    line(
        "revokedAt",
        if g.revokedAt == 0 {
            "(never)".to_string()
        } else {
            g.revokedAt.to_string()
        },
    );
    Ok(())
}

async fn show_offer(
    rpc_url: Option<String>,
    dir: PathBuf,
    chain_id: u64,
    id: U256,
) -> Result<()> {
    let dep = load_deployment(&dir, chain_id)?;
    let c = dep.contracts()?;
    let provider = ProviderBuilder::new()
        .connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    let license = ILicenseRegistry::new(c.license, &provider);
    let o = license
        .offerOf(id)
        .call()
        .await
        .with_context(|| format!("offerOf({id}) failed (does the offer exist?)"))?;

    println!("chain {chain_id} · offer #{id}");
    line(
        "status",
        format!("{} ({})", status_name(&OFFER_STATUS, o.status), o.status),
    );
    line("grantor", o.grantor);
    line("beneficiary", o.beneficiary);
    line("price", format!("{} (token {})", o.price, o.token));
    line("workId", o.workId);
    line("worksRoot", o.worksRoot);
    line("deedHash", o.deedHash);
    line("scopeHash", o.scopeHash);
    line("offerExpiresAt", o.offerExpiresAt);
    line("acceptedBy", o.acceptedBy);
    line("grantTokenId", o.acceptedGrantTokenId);
    Ok(())
}

async fn show_manifest(
    rpc_url: Option<String>,
    dir: PathBuf,
    chain_id: u64,
    id: U256,
) -> Result<()> {
    let dep = load_deployment(&dir, chain_id)?;
    let c = dep.contracts()?;
    let provider = ProviderBuilder::new()
        .connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    let model = IModelRegistry::new(c.model, &provider);
    let license = ILicenseRegistry::new(c.license, &provider);

    let m = model
        .getManifest(id)
        .call()
        .await
        .with_context(|| format!("getManifest({id}) failed"))?;

    println!("chain {chain_id} · manifest #{id}");
    line("operator", m.operator);
    line("manifestHash", m.manifestHash);
    line("manifestURI", m.manifestURI);
    line("publishedAt", m.publishedAt);
    line("active", m.active);
    line(
        "coverageUid",
        if m.coverageUid.is_zero() {
            "(none)".to_string()
        } else {
            m.coverageUid.to_string()
        },
    );

    let tokens = model
        .linkedLicenses(id)
        .call()
        .await
        .with_context(|| format!("linkedLicenses({id}) failed"))?;
    println!("  linked licenses ({}):", tokens.len());
    for t in tokens {
        let g = license.grantOf(t).call().await?;
        let active = license.isActive(t).call().await.unwrap_or(false);
        let exists = license.exists(t).call().await.unwrap_or(false);
        let holder = if exists {
            license
                .ownerOf(t)
                .call()
                .await
                .map(|a| a.to_string())
                .unwrap_or_else(|_| "(unknown)".to_string())
        } else {
            "(none)".to_string()
        };
        let suffix = if active { " (active)" } else { "" };
        println!(
            "    #{}  {}{}  holder={}  workId={}",
            t,
            status_name(&GRANT_STATUS, g.status),
            suffix,
            holder,
            g.workId
        );
    }
    Ok(())
}
