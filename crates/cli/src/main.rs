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
use alloy_primitives::{Address, U256};
use alloy_provider::{Provider, ProviderBuilder};
use alloy_sol_types::sol;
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
    }

    #[sol(rpc)]
    interface ILicenseRegistry {
        function grantOf(uint256 tokenId) external view returns (Grant memory);
        function isActive(uint256 tokenId) external view returns (bool);
        function exists(uint256 tokenId) external view returns (bool);
        function ownerOf(uint256 tokenId) external view returns (address);
        function isAuthorizedUser(uint256 tokenId, address who) external view returns (bool);
        function offerOf(uint256 offerId) external view returns (Offer memory);
    }

    #[sol(rpc)]
    interface IModelRegistry {
        function getManifest(uint256 manifestId) external view returns (Manifest memory);
        function linkedLicenses(uint256 manifestId) external view returns (uint256[]);
    }
}

const WORK_STATUS: [&str; 5] = ["None", "Claimed", "Verified", "Disputed", "Voided"];
const GRANT_STATUS: [&str; 6] = [
    "None",
    "Active",
    "Revoked",
    "Disputed",
    "Voided",
    "Superseded",
];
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
    /// keccak256 of the exact deed text (UTF-8). Prefer --file: text passed as an
    /// argument is visible in shell history and process listings.
    Deed {
        /// deed text passed directly (visible in shell history)
        text: Option<String>,
        /// read the deed text from a file instead (avoids shell history)
        #[arg(long)]
        file: Option<PathBuf>,
    },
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
    if s.is_empty() {
        bail!("invalid integer: empty input");
    }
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
    let text =
        std::fs::read_to_string(path).with_context(|| format!("cannot read {}", path.display()))?;
    serde_json::from_str(&text).with_context(|| format!("invalid JSON in {}", path.display()))
}

fn resolve_rpc(rpc_url: Option<String>, chain_id: u64) -> Result<String> {
    match rpc_url {
        Some(u) if !u.is_empty() => Ok(u),
        _ if chain_id == 31337 => Ok("http://127.0.0.1:8545".to_string()),
        _ => bail!("pass --rpc-url or set RPC_URL to an RPC endpoint for this chain"),
    }
}

/// Verifies the RPC endpoint really serves `chain_id` and that the registry
/// addresses hold contract code before any read is reported as fact.
async fn check_endpoint<P: Provider>(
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

async fn run_hash(cmd: HashCommand) -> Result<()> {
    match cmd {
        HashCommand::Deed { text, file } => {
            let deed_text = match (text, file) {
                (Some(_), Some(_)) => bail!("pass either deed text or --file, not both"),
                (None, Some(path)) => std::fs::read_to_string(&path)
                    .with_context(|| format!("cannot read {}", path.display()))?,
                (Some(t), None) => t,
                (None, None) => bail!("pass the deed text or --file <path>"),
            };
            println!("{}", enc::deed_hash(&deed_text));
        }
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
        Command::Work { chain_id, id } => show_work(rpc_url, dir, chain_id, parse_u256(&id)?).await,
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
    let provider = ProviderBuilder::new().connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    check_endpoint(&provider, chain_id, &[("workRegistry", c.work)]).await?;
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
    line("verifiedAt", w.verifiedAt);
    line("terminatedAt", w.terminatedAt);
    Ok(())
}

async fn show_grant(rpc_url: Option<String>, dir: PathBuf, chain_id: u64, id: U256) -> Result<()> {
    let dep = load_deployment(&dir, chain_id)?;
    let c = dep.contracts()?;
    let provider = ProviderBuilder::new().connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    check_endpoint(&provider, chain_id, &[("licenseRegistry", c.license)]).await?;
    let license = ILicenseRegistry::new(c.license, &provider);
    let g = license
        .grantOf(id)
        .call()
        .await
        .with_context(|| format!("grantOf({id}) failed"))?;

    if g.status == 0 {
        bail!("grant #{id} does not exist");
    }

    let exists = license
        .exists(id)
        .call()
        .await
        .with_context(|| format!("exists({id}) failed"))?;
    let holder = if exists {
        license
            .ownerOf(id)
            .call()
            .await
            .with_context(|| format!("ownerOf({id}) failed"))?
            .to_string()
    } else {
        "(none)".to_string()
    };
    let active = license
        .isActive(id)
        .call()
        .await
        .with_context(|| format!("isActive({id}) failed"))?;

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

async fn show_offer(rpc_url: Option<String>, dir: PathBuf, chain_id: u64, id: U256) -> Result<()> {
    let dep = load_deployment(&dir, chain_id)?;
    let c = dep.contracts()?;
    let provider = ProviderBuilder::new().connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    check_endpoint(&provider, chain_id, &[("licenseRegistry", c.license)]).await?;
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
    let provider = ProviderBuilder::new().connect_http(resolve_rpc(rpc_url, chain_id)?.parse()?);
    check_endpoint(
        &provider,
        chain_id,
        &[("modelRegistry", c.model), ("licenseRegistry", c.license)],
    )
    .await?;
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
        let g = license
            .grantOf(t)
            .call()
            .await
            .with_context(|| format!("grantOf({t}) failed"))?;
        let active = license
            .isActive(t)
            .call()
            .await
            .with_context(|| format!("isActive({t}) failed"))?;
        let exists = license
            .exists(t)
            .call()
            .await
            .with_context(|| format!("exists({t}) failed"))?;
        let holder = if exists {
            license
                .ownerOf(t)
                .call()
                .await
                .with_context(|| format!("ownerOf({t}) failed"))?
                .to_string()
        } else {
            "(none)".to_string()
        };
        let live = license
            .isAuthorizedUser(t, m.operator)
            .call()
            .await
            .with_context(|| format!("isAuthorizedUser({t}, operator) failed"))?;
        let suffix = if active { " (active)" } else { "" };
        let live_suffix = if live {
            ", live for operator"
        } else {
            ", NOT live for operator"
        };
        println!(
            "    #{}  {}{}  holder={}  workId={}{}",
            t,
            status_name(&GRANT_STATUS, g.status),
            suffix,
            holder,
            g.workId,
            live_suffix
        );
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloy_sol_types::SolStruct;

    #[test]
    fn parse_u256_accepts_decimal_and_hex() {
        assert_eq!(parse_u256("42").unwrap(), U256::from(42));
        assert_eq!(parse_u256("0x2a").unwrap(), U256::from(42));
        assert!(parse_u256("not-a-number").is_err());
        assert!(parse_u256("").is_err());
    }

    #[test]
    fn status_name_maps_and_bounds_checks() {
        assert_eq!(status_name(&WORK_STATUS, 2), "Verified");
        assert_eq!(status_name(&GRANT_STATUS, 5), "Superseded");
        assert_eq!(status_name(&OFFER_STATUS, 1), "Open");
        assert_eq!(status_name(&GRANT_STATUS, 99), "Unknown");
    }

    #[test]
    fn deployment_json_parses_and_validates_addresses() {
        let text = r#"{
            "chainId": 31337,
            "paymentToken": "0x0000000000000000000000000000000000000001",
            "workRegistry": "0x0000000000000000000000000000000000000002",
            "licenseRegistry": "0x0000000000000000000000000000000000000003",
            "modelRegistry": "0x0000000000000000000000000000000000000004"
        }"#;
        let dep: Deployment = serde_json::from_str(text).unwrap();
        assert_eq!(dep.chain_id, 31337);
        let c = dep.contracts().unwrap();
        assert_eq!(
            c.work,
            "0x0000000000000000000000000000000000000002"
                .parse::<Address>()
                .unwrap()
        );

        let bad = text.replace("0x0000000000000000000000000000000000000002", "0xZZ");
        let dep_bad: Deployment = serde_json::from_str(&bad).unwrap();
        assert!(dep_bad.contracts().is_err());
    }

    #[test]
    fn cli_parses_inspect_and_hash_commands() {
        let cli = Cli::try_parse_from(["registry-cli", "grant", "8453", "7"]).unwrap();
        match cli.command {
            Command::Grant { chain_id, id } => {
                assert_eq!(chain_id, 8453);
                assert_eq!(id, "7");
            }
            _ => panic!("expected grant command"),
        }

        let cli = Cli::try_parse_from([
            "registry-cli",
            "--rpc-url",
            "http://localhost:8545",
            "hash",
            "merkle",
            "7",
            "9",
        ])
        .unwrap();
        assert_eq!(cli.rpc_url.as_deref(), Some("http://localhost:8545"));
        match cli.command {
            Command::Hash(HashCommand::Merkle { work_ids }) => {
                assert_eq!(work_ids, vec!["7", "9"]);
            }
            _ => panic!("expected hash merkle"),
        }

        let cli =
            Cli::try_parse_from(["registry-cli", "hash", "deed", "--file", "deed.txt"]).unwrap();
        match cli.command {
            Command::Hash(HashCommand::Deed { text, file }) => {
                assert!(text.is_none());
                assert_eq!(file.unwrap(), PathBuf::from("deed.txt"));
            }
            _ => panic!("expected hash deed"),
        }
    }

    // Keeps the hand-written `sol!` structs in sync with the compiled Solidity ABI.
    // The contract artefacts come from `forge build` (run before `cargo test` in CI).
    #[test]
    fn sol_structs_match_compiled_artifacts() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../out");
        if !root.exists() {
            if std::env::var_os("SKIP_ABI_DRIFT_CHECK").is_some() {
                eprintln!("skipping ABI drift check (SKIP_ABI_DRIFT_CHECK is set)");
                return;
            }
            panic!(
                "out/ not found: run `forge build` before `cargo test` (or set SKIP_ABI_DRIFT_CHECK=1 to skip)"
            );
        }

        let cases: [(&str, &str, &str, String); 4] = [
            (
                "WorkRegistry.sol/WorkRegistry.json",
                "getWork",
                "Work",
                <Work as SolStruct>::eip712_encode_type().into_owned(),
            ),
            (
                "LicenseRegistry.sol/LicenseRegistry.json",
                "grantOf",
                "Grant",
                <Grant as SolStruct>::eip712_encode_type().into_owned(),
            ),
            (
                "LicenseRegistry.sol/LicenseRegistry.json",
                "offerOf",
                "Offer",
                <Offer as SolStruct>::eip712_encode_type().into_owned(),
            ),
            (
                "ModelRegistry.sol/ModelRegistry.json",
                "getManifest",
                "Manifest",
                <Manifest as SolStruct>::eip712_encode_type().into_owned(),
            ),
        ];

        for (artifact, function, struct_name, expected) in cases {
            let path = root.join(artifact);
            let text = std::fs::read_to_string(&path)
                .unwrap_or_else(|e| panic!("cannot read {}: {e}", path.display()));
            let json: serde_json::Value = serde_json::from_str(&text).unwrap();
            let abi = json["abi"].as_array().expect("abi array");
            let func = abi
                .iter()
                .find(|item| item["type"] == "function" && item["name"].as_str() == Some(function))
                .unwrap_or_else(|| panic!("function {function} not found in {artifact}"));
            let components = func["outputs"][0]["components"]
                .as_array()
                .unwrap_or_else(|| panic!("{function} output is not a tuple struct"));
            let fields: Vec<String> = components
                .iter()
                .map(|c| {
                    format!(
                        "{} {}",
                        c["type"].as_str().expect("component type"),
                        c["name"].as_str().expect("component name")
                    )
                })
                .collect();
            let actual_from_abi = format!("{struct_name}({})", fields.join(","));
            assert_eq!(
                actual_from_abi, expected,
                "Rust sol! mirror `{struct_name}` drifted from Solidity ABI ({artifact}::{function})"
            );
        }
    }
}
