//! Guided deployment wizard for the Open AI Licensing Registry (`registry-cli setup`).
//!
//! Interactive mode walks a deployer through network selection, key handling, role
//! and payment-token configuration, a deployment simulation, an explicit broadcast
//! confirmation, and post-deploy verification. Non-interactive mode mirrors the
//! environment-variable contract of `script/Deploy.s.sol` for automation and CI.
//!
//! The wizard never writes private keys or API keys to disk. It invokes the Foundry
//! `Deploy.s.sol` script as a child process with the validated configuration and
//! overrides/removes the deployment-related environment variables it manages
//! (`plan_env`); other inherited environment variables are otherwise left as-is.

use std::env;
use std::io::{self, IsTerminal, Write};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::str::FromStr;

use ailr_cli::load_deployment;
use alloy_primitives::{keccak256, Address, B256, U256};
use alloy_provider::{Provider, ProviderBuilder};
use alloy_signer_local::PrivateKeySigner;
use alloy_sol_types::sol;
use anyhow::{anyhow, bail, Context, Result};
use clap::Args;
use crossterm::event::{self, Event, KeyCode, KeyEventKind, KeyModifiers};
use crossterm::terminal;

sol! {
    #[sol(rpc)]
    interface IAccessControl {
        function hasRole(bytes32 role, address account) external view returns (bool);
    }
}

#[derive(Args, Debug, Clone)]
pub struct SetupArgs {
    /// Project root containing script/Deploy.s.sol and foundry.toml (default: current directory)
    #[arg(long, default_value = ".")]
    pub root: PathBuf,
    /// Run without prompts using the same environment variables as Deploy.s.sol
    #[arg(long)]
    pub non_interactive: bool,
    /// Broadcast the deployment (non-interactive mode does not broadcast without this)
    #[arg(long)]
    pub yes: bool,
    /// Run the deployment simulation only; never broadcast
    #[arg(long)]
    pub dry_run: bool,
    /// Allow replacing an existing deployments/<chainId>.json (sets OVERWRITE_DEPLOYMENT)
    #[arg(long)]
    pub overwrite: bool,
}

#[derive(Debug, Clone)]
struct KnownNetwork {
    chain_id: u64,
    label: &'static str,
    rpc: &'static str,
    is_testnet: bool,
}

const KNOWN_NETWORKS: [KnownNetwork; 5] = [
    KnownNetwork {
        chain_id: 8453,
        label: "Base",
        rpc: "https://mainnet.base.org",
        is_testnet: false,
    },
    KnownNetwork {
        chain_id: 84532,
        label: "Base Sepolia",
        rpc: "https://sepolia.base.org",
        is_testnet: true,
    },
    KnownNetwork {
        chain_id: 10,
        label: "OP Mainnet",
        rpc: "https://mainnet.optimism.io",
        is_testnet: false,
    },
    KnownNetwork {
        chain_id: 42161,
        label: "Arbitrum One",
        rpc: "https://arb1.arbitrum.io/rpc",
        is_testnet: false,
    },
    KnownNetwork {
        chain_id: 31337,
        label: "Local Anvil",
        rpc: "http://127.0.0.1:8545",
        is_testnet: true,
    },
];

const LOCAL_CHAIN_ID: u64 = 31337;
const WEI_PER_NATIVE: u64 = 1_000_000_000_000_000_000;

/// Validated deployment plan; the private key is kept separate and never stored here.
struct Plan {
    root: PathBuf,
    chain_id: u64,
    network_label: String,
    is_testnet: bool,
    rpc_url: String,
    deployer: Address,
    admin: Address,
    payment_token: Option<Address>,
    mock_token: bool,
    verifier: Option<Address>,
    arbiter: Option<Address>,
    disputer: Option<Address>,
    auditor: Option<Address>,
    renounce_admin: bool,
    overwrite: bool,
    balance: U256,
}

/// Entry point called from the `registry-cli` binary.
pub async fn run(args: SetupArgs, cli_rpc_url: Option<String>) -> Result<()> {
    let root = args
        .root
        .canonicalize()
        .with_context(|| format!("project root not found: {}", args.root.display()))?;
    if !root.join("script").join("Deploy.s.sol").is_file() {
        bail!(
            "script/Deploy.s.sol not found under {}.\nRun this command from the repository root, or pass --root <path-to-repo>.",
            display_path(&root)
        );
    }
    let forge_bin = env::var("FORGE_BIN")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "forge".to_string());
    let python_bin = env::var("PYTHON_BIN")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "python3".to_string());
    let forge_version = match Command::new(&forge_bin).arg("--version").output() {
        Ok(out) if out.status.success() => String::from_utf8_lossy(&out.stdout).trim().to_string(),
        Ok(out) => bail!("`{forge_bin} --version` failed (status {})", out.status),
        Err(e) => bail!(
            "`{forge_bin}` was not found or could not run ({e}).\nInstall Foundry (https://getfoundry.sh) or set FORGE_BIN, then re-run."
        ),
    };
    let forge_line = forge_version
        .lines()
        .next()
        .unwrap_or(&forge_bin)
        .trim()
        .to_string();

    println!("AILR - Open AI Licensing Registry deployment setup");
    println!("  project root : {}", display_path(&root));
    println!("  Foundry      : {forge_line}");

    if args.non_interactive {
        println!("  mode         : non-interactive (environment variables)");
        return run_non_interactive(&args, &root, &forge_bin, &python_bin, cli_rpc_url).await;
    }

    run_interactive(&args, &root, &forge_bin, &python_bin, cli_rpc_url).await
}

// ---------------------------------------------------------------------------
// Interactive wizard
// ---------------------------------------------------------------------------

async fn run_interactive(
    args: &SetupArgs,
    root: &Path,
    forge_bin: &str,
    python_bin: &str,
    cli_rpc_url: Option<String>,
) -> Result<()> {
    println!();
    println!("====================================================================");
    println!("  Guided deployment setup");
    println!("====================================================================");
    println!("  This wizard guides you through a safe deployment:");
    println!("    1. network + RPC endpoint (verifies chain ID)");
    println!("    2. deployer key (never written to disk)");
    println!("    3. admin + custodian roles");
    println!("    4. payment token for offers and royalties");
    println!("    5. review, simulate, then broadcast Deploy.s.sol");
    println!("    6. verify code, roles and (optionally) explorer sources");
    println!("  Ctrl-C cancels at any prompt. No transaction is sent without final confirmation.");

    // ---- Step 1: network & RPC ------------------------------------------
    println!("\n[1/6] Network & RPC");
    let (chain_id, network_label, rpc_url, is_testnet) = 'network: loop {
        println!("  [1] Base             - mainnet, chain 8453, built-in USDC");
        println!("  [2] Base Sepolia     - testnet, chain 84532, built-in USDC");
        println!("  [3] OP Mainnet       - mainnet, chain 10, built-in USDC");
        println!("  [4] Arbitrum One     - mainnet, chain 42161, built-in USDC");
        println!("  [5] Local Anvil      - local test chain 31337, opt-in MockUSDC");
        println!("  [6] Custom EVM chain");
        let choice = ask("  Select network [1-6]", Some("2"))?;
        let (expected_chain, label, default_rpc, is_testnet) = match choice.as_str() {
            "1" => (
                KNOWN_NETWORKS[0].chain_id,
                KNOWN_NETWORKS[0].label.to_string(),
                KNOWN_NETWORKS[0].rpc.to_string(),
                KNOWN_NETWORKS[0].is_testnet,
            ),
            "2" => (
                KNOWN_NETWORKS[1].chain_id,
                KNOWN_NETWORKS[1].label.to_string(),
                KNOWN_NETWORKS[1].rpc.to_string(),
                KNOWN_NETWORKS[1].is_testnet,
            ),
            "3" => (
                KNOWN_NETWORKS[2].chain_id,
                KNOWN_NETWORKS[2].label.to_string(),
                KNOWN_NETWORKS[2].rpc.to_string(),
                KNOWN_NETWORKS[2].is_testnet,
            ),
            "4" => (
                KNOWN_NETWORKS[3].chain_id,
                KNOWN_NETWORKS[3].label.to_string(),
                KNOWN_NETWORKS[3].rpc.to_string(),
                KNOWN_NETWORKS[3].is_testnet,
            ),
            "5" => (
                KNOWN_NETWORKS[4].chain_id,
                KNOWN_NETWORKS[4].label.to_string(),
                KNOWN_NETWORKS[4].rpc.to_string(),
                KNOWN_NETWORKS[4].is_testnet,
            ),
            "6" => {
                let id = ask_chain_id()?;
                (
                    id,
                    network_label_for(id),
                    default_rpc_for(id).unwrap_or("").to_string(),
                    is_testnet_chain(id),
                )
            }
            _ => {
                println!("  ! enter a number from 1 to 6");
                continue;
            }
        };
        let mut rpc_default = cli_rpc_url
            .clone()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(default_rpc);
        loop {
            let rpc_url = if rpc_default.trim().is_empty() {
                ask_required("  RPC URL (http:// or https://)")?
            } else {
                ask("  RPC URL", Some(&rpc_default))?
            };
            match probe_network(&rpc_url, Some(expected_chain)).await {
                Ok(actual) => {
                    let block = match connect_provider(&rpc_url) {
                        Ok(p) => match p.get_block_number().await {
                            Ok(b) => format!("{b}"),
                            Err(_) => "?".to_string(),
                        },
                        Err(_) => "?".to_string(),
                    };
                    println!("  [ok] Connected to chain {actual} ({label}), block {block}");
                    break 'network (expected_chain, label, rpc_url, is_testnet);
                }
                Err(e) => {
                    println!("  [fail] {e:#}");
                    if expected_chain == LOCAL_CHAIN_ID {
                        println!("         Start a local node first: anvil --port 8545");
                    }
                    rpc_default = rpc_url;
                    if !ask_yn("  Try another RPC URL?", true)? {
                        bail!("cancelled before deployment");
                    }
                }
            }
        }
    };

    let provider = connect_provider(&rpc_url)?;

    // ---- Step 2: deployer key & balance --------------------------------
    println!("\n[2/6] Deployer key & balance");
    let (key_hex, deployer) = prompt_private_key()?;
    let balance = provider
        .get_balance(deployer)
        .await
        .with_context(|| format!("could not read native balance for {deployer}"))?;
    println!("  Deployer : {deployer}");
    println!("  Balance  : {}", format_native_balance(balance));
    if balance.is_zero() {
        println!("  [warn] Balance is zero - deployment transactions need gas.");
        if !ask_yn("  Continue anyway?", false)? {
            bail!("cancelled: fund the deployer address before deploying");
        }
    } else if balance < U256::from(1_000_000_000_000_000u64) {
        println!("  [note] Balance is very low; the deployment may run out of gas.");
    }

    // ---- Step 3: admin & custodian roles -------------------------------
    println!("\n[3/6] Admin & custodian roles");
    let admin_default = deployer.to_string();
    let admin = loop {
        let raw = ask("  Admin address (receives all roles)", Some(&admin_default))?;
        match parse_nonzero_address(&raw) {
            Ok(a) => break a,
            Err(e) => println!("  ! {e}"),
        }
    };
    let mut verifier = None;
    let mut arbiter = None;
    let mut disputer = None;
    let mut auditor = None;
    let mut renounce_admin = false;

    if admin == deployer {
        println!("  Admin is the deployer, so the deploy script can hand over roles now.");
        if ask_yn(
            "  Hand over custodian roles to separate addresses during deployment?",
            false,
        )? {
            let ask_role = |label: &str| -> Result<Option<Address>> {
                loop {
                    let raw = ask(
                        &format!("  {label} address (blank = leave with admin)"),
                        None,
                    )?;
                    if raw.is_empty() {
                        return Ok(None);
                    }
                    match parse_nonzero_address(&raw) {
                        Ok(a) if a == deployer => {
                            println!("  ! must differ from the deployer (Deploy.s.sol rule)");
                        }
                        Ok(a) => return Ok(Some(a)),
                        Err(e) => println!("  ! {e}"),
                    }
                }
            };
            verifier = ask_role("VERIFIER")?;
            arbiter = ask_role("ARBITER")?;
            disputer = ask_role("DISPUTER")?;
            auditor = ask_role("AUDITOR")?;
            let all_set =
                verifier.is_some() && arbiter.is_some() && disputer.is_some() && auditor.is_some();
            if !all_set {
                if verifier.is_none()
                    && arbiter.is_none()
                    && disputer.is_none()
                    && auditor.is_none()
                {
                    println!("  No addresses entered - the admin keeps all roles.");
                } else {
                    println!("  Partial handover: unset roles stay with admin. Renounce requires all four addresses; skipping.");
                }
            } else {
                renounce_admin = ask_yn(
                    "  Renounce the deployer's admin + bootstrap roles after handover? (irreversible)",
                    false,
                )?;
                if renounce_admin {
                    println!("  [note] After handover the deployer/admin will hold no roles.");
                }
            }
        } else {
            println!("  Roles will stay with admin (the deployer). Hand them to a multisig later, or re-run setup with handover.");
        }
    } else {
        println!("  Admin is not the deployer. The deploy script only hands over roles when ADMIN_ADDRESS == deployer;");
        println!("  all roles go to admin, who can grant roles later.");
    }

    // ---- Step 4: payment token -----------------------------------------
    println!("\n[4/6] Payment token");
    let (payment_token, mock_token) = prompt_payment_token(&provider, chain_id).await?;

    // ---- Step 5: review, simulate, confirm, broadcast ------------------
    println!("\n[5/6] Review & deploy");
    let deployments_dir = root.join("deployments");
    let descriptor = deployments_dir.join(format!("{chain_id}.json"));
    let mut overwrite = args.overwrite || env_bool("OVERWRITE_DEPLOYMENT");
    if descriptor.exists() {
        if overwrite {
            println!(
                "  [note] Existing descriptor will be overwritten: {}",
                descriptor.display()
            );
        } else if ask_yn(
            &format!("  {} exists. Overwrite it?", descriptor.display()),
            false,
        )? {
            overwrite = true;
        } else {
            bail!("cancelled: existing deployment descriptor kept");
        }
    }
    let plan = Plan {
        root: root.to_path_buf(),
        chain_id,
        network_label,
        is_testnet,
        rpc_url,
        deployer,
        admin,
        payment_token,
        mock_token,
        verifier,
        arbiter,
        disputer,
        auditor,
        renounce_admin,
        overwrite,
        balance,
    };
    print_plan(&plan);

    let backup = DescriptorBackup::capture(&descriptor)?;
    println!("\n  Running deployment simulation (no transactions will be sent)...");
    if let Err(e) = run_forge(root, forge_bin, &plan, &key_hex, false) {
        return Err(restore_after_error(&backup, e));
    }
    println!("  [ok] Simulation succeeded.");

    if args.dry_run {
        backup.restore()?;
        println!("\nDry run complete - nothing was broadcast.");
        return Ok(());
    }

    let confirmed = if is_testnet {
        ask_yn("\n  Broadcast deployment now?", true)?
    } else {
        println!(
            "\n  [warn] LIVE NETWORK: chain {} - this sends real transactions and spends gas.",
            plan.chain_id
        );
        let typed = read_line(&format!(
            "  Type DEPLOY to broadcast on {} (anything else aborts): ",
            plan.network_label
        ))?;
        typed == "DEPLOY"
    };
    if !confirmed {
        backup.restore()?;
        println!("Aborted before broadcast - nothing was sent.");
        return Ok(());
    }

    // Remove the simulated descriptor before broadcasting: Deploy.s.sol refuses to
    // overwrite an existing descriptor unless OVERWRITE_DEPLOYMENT is set.
    backup.restore()?;
    println!("  Broadcasting via forge script --broadcast ...");
    if let Err(e) = run_forge(root, forge_bin, &plan, &key_hex, true) {
        return Err(restore_after_error(&backup, e));
    }
    println!("  [ok] Deployment broadcast.");
    post_deploy(&plan, python_bin, true).await
}

// ---------------------------------------------------------------------------
// Non-interactive mode
// ---------------------------------------------------------------------------

async fn run_non_interactive(
    args: &SetupArgs,
    root: &Path,
    forge_bin: &str,
    python_bin: &str,
    cli_rpc_url: Option<String>,
) -> Result<()> {
    let rpc_url = cli_rpc_url
        .filter(|s| !s.trim().is_empty())
        .or_else(|| env_opt("RPC_URL"))
        .context("set RPC_URL or pass --rpc-url <url> in non-interactive mode")?;
    let provider = connect_provider(&rpc_url)?;
    let chain_id = provider.get_chain_id().await.with_context(|| {
        format!("could not reach RPC endpoint '{rpc_url}' (eth_chainId failed)")
    })?;
    let network_label = network_label_for(chain_id);
    let is_testnet = is_testnet_chain(chain_id);

    let env_key =
        env_opt("PRIVATE_KEY").context("PRIVATE_KEY must be set in non-interactive mode")?;
    let (key_hex, deployer) = parse_private_key(&env_key)?;
    let admin = match env_opt("ADMIN_ADDRESS") {
        Some(raw) => parse_nonzero_address(&raw)?,
        None => deployer,
    };
    let verifier = parse_optional_env_address("VERIFIER_ADDRESS")?;
    let arbiter = parse_optional_env_address("ARBITER_ADDRESS")?;
    let disputer = parse_optional_env_address("DISPUTER_ADDRESS")?;
    let auditor = parse_optional_env_address("AUDITOR_ADDRESS")?;
    let any_handover =
        verifier.is_some() || arbiter.is_some() || disputer.is_some() || auditor.is_some();
    let renounce_admin = env_bool("RENOUNCE_ADMIN");
    if (any_handover || renounce_admin) && admin != deployer {
        bail!("role handover requires ADMIN_ADDRESS == deployer (Deploy.s.sol rule)");
    }
    for (name, addr) in [
        ("VERIFIER_ADDRESS", verifier),
        ("ARBITER_ADDRESS", arbiter),
        ("DISPUTER_ADDRESS", disputer),
        ("AUDITOR_ADDRESS", auditor),
    ] {
        if addr == Some(deployer) {
            bail!("{name} must differ from the deployer (Deploy.s.sol rule)");
        }
    }
    if renounce_admin
        && !(verifier.is_some() && arbiter.is_some() && disputer.is_some() && auditor.is_some())
    {
        bail!(
            "RENOUNCE_ADMIN requires all four of VERIFIER_ADDRESS, ARBITER_ADDRESS, DISPUTER_ADDRESS and AUDITOR_ADDRESS"
        );
    }

    let mut payment_token = None;
    let mut mock_token = false;
    if let Some(raw) = env_opt("PAYMENT_TOKEN") {
        let addr: Address = raw
            .parse()
            .map_err(|e| anyhow!("PAYMENT_TOKEN is not a valid address: {e}"))?;
        if addr != Address::ZERO {
            if !has_code(&provider, addr).await? {
                bail!("PAYMENT_TOKEN {addr} has no contract code on chain {chain_id}");
            }
            payment_token = Some(addr);
        }
    }
    if payment_token.is_none() {
        if let Some(addr) = known_payment_token(chain_id) {
            if !has_code(&provider, addr).await? {
                bail!("built-in payment token {addr} has no code on chain {chain_id}");
            }
            payment_token = Some(addr);
        } else if chain_id == LOCAL_CHAIN_ID && env_bool("ALLOW_MOCK_USDC") {
            mock_token = true;
        } else {
            bail!(
                "no payment token configured: set PAYMENT_TOKEN, or set ALLOW_MOCK_USDC=true on chain 31337"
            );
        }
    }

    let overwrite = args.overwrite || env_bool("OVERWRITE_DEPLOYMENT");
    let descriptor = root.join("deployments").join(format!("{chain_id}.json"));
    if descriptor.exists() && !overwrite {
        bail!(
            "deployment descriptor {} exists; pass --overwrite or set OVERWRITE_DEPLOYMENT=true",
            display_path(&descriptor)
        );
    }
    let balance = provider
        .get_balance(deployer)
        .await
        .with_context(|| format!("could not read native balance for {deployer}"))?;
    if balance.is_zero() {
        bail!("deployer {deployer} has zero native balance; fund it before deploying");
    }

    let plan = Plan {
        root: root.to_path_buf(),
        chain_id,
        network_label,
        is_testnet,
        rpc_url,
        deployer,
        admin,
        payment_token,
        mock_token,
        verifier,
        arbiter,
        disputer,
        auditor,
        renounce_admin,
        overwrite,
        balance,
    };
    print_plan(&plan);

    let backup = DescriptorBackup::capture(&descriptor)?;
    println!("\nRunning deployment simulation (no transactions sent)...");
    if let Err(e) = run_forge(root, forge_bin, &plan, &key_hex, false) {
        return Err(restore_after_error(&backup, e));
    }
    println!("[ok] Simulation succeeded.");

    if args.dry_run {
        backup.restore()?;
        println!("Dry run complete - nothing was broadcast.");
        return Ok(());
    }
    if !args.yes {
        backup.restore()?;
        println!(
            "Non-interactive mode does not broadcast without --yes. Re-run with --yes to broadcast."
        );
        return Ok(());
    }
    if !is_testnet {
        println!("[warn] LIVE NETWORK chain {chain_id}: broadcasting because --yes was supplied.");
    }
    // Restore/remove the simulation descriptor before broadcasting: Deploy.s.sol
    // has an anti-overwrite guard and the broadcast run must create a fresh one.
    backup.restore()?;
    if let Err(e) = run_forge(root, forge_bin, &plan, &key_hex, true) {
        return Err(restore_after_error(&backup, e));
    }
    println!("[ok] Deployment broadcast.");
    post_deploy(&plan, python_bin, false).await
}

// ---------------------------------------------------------------------------
// Network, provider and plan helpers
// ---------------------------------------------------------------------------

fn display_path(path: &Path) -> String {
    let raw = path.display().to_string();
    raw.strip_prefix(r"\\?\").unwrap_or(&raw).to_string()
}

/// Remembers the previous descriptor so a simulation / aborted run never leaves a
/// simulated `deployments/<chainId>.json` behind (forge writes it even without --broadcast).
struct DescriptorBackup {
    path: PathBuf,
    previous: Option<Vec<u8>>,
}

impl DescriptorBackup {
    fn capture(path: &Path) -> Result<Self> {
        let previous = if path.exists() {
            Some(
                std::fs::read(path)
                    .with_context(|| format!("could not read {}", display_path(path)))?,
            )
        } else {
            None
        };
        Ok(Self {
            path: path.to_path_buf(),
            previous,
        })
    }

    fn restore(&self) -> Result<()> {
        if let Some(bytes) = &self.previous {
            std::fs::write(&self.path, bytes)
                .with_context(|| format!("could not restore {}", display_path(&self.path)))?;
        } else if self.path.exists() {
            std::fs::remove_file(&self.path)
                .with_context(|| format!("could not remove {}", display_path(&self.path)))?;
            if let Some(parent) = self.path.parent() {
                let _ = std::fs::remove_dir(parent); // only succeeds if it is empty
            }
        }
        Ok(())
    }
}

fn restore_after_error(backup: &DescriptorBackup, error: anyhow::Error) -> anyhow::Error {
    match backup.restore() {
        Ok(()) => error,
        Err(restore_error) => error.context(format!(
            "also failed to restore descriptor: {restore_error:#}"
        )),
    }
}

fn connect_provider(rpc_url: &str) -> Result<impl Provider> {
    let url = rpc_url
        .parse()
        .with_context(|| format!("invalid RPC URL '{rpc_url}' (expected http:// or https://)"))?;
    Ok(ProviderBuilder::new().connect_http(url))
}

async fn probe_network(rpc_url: &str, expected: Option<u64>) -> Result<u64> {
    let provider = connect_provider(rpc_url)?;
    let actual = provider.get_chain_id().await.with_context(|| {
        format!("could not reach RPC endpoint '{rpc_url}' (eth_chainId failed)")
    })?;
    if let Some(exp) = expected {
        if actual != exp {
            bail!("RPC endpoint is on chain {actual}, but chain {exp} was requested");
        }
    }
    Ok(actual)
}

async fn has_code<P: Provider>(provider: &P, address: Address) -> Result<bool> {
    let code = provider
        .get_code_at(address)
        .await
        .with_context(|| format!("eth_getCode failed for {address}"))?;
    Ok(!code.is_empty())
}

fn known_payment_token(chain_id: u64) -> Option<Address> {
    let raw = match chain_id {
        10 => "0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85",
        8453 => "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913",
        42161 => "0xaf88d065e77c8cC2239327C5EDb3A432268e5831",
        84532 => "0x036CbD53842c5426634e7929541eC2318f3dCF7e",
        _ => return None,
    };
    raw.parse().ok()
}

fn default_rpc_for(chain_id: u64) -> Option<&'static str> {
    KNOWN_NETWORKS
        .iter()
        .find(|n| n.chain_id == chain_id)
        .map(|n| n.rpc)
}

fn network_label_for(chain_id: u64) -> String {
    match chain_id {
        8453 => "Base".to_string(),
        84532 => "Base Sepolia".to_string(),
        10 => "OP Mainnet".to_string(),
        42161 => "Arbitrum One".to_string(),
        31337 => "Local Anvil".to_string(),
        other => format!("Custom chain {other}"),
    }
}

fn is_testnet_chain(chain_id: u64) -> bool {
    matches!(
        chain_id,
        31337 | 84532 | 11155111 | 17000 | 560048 | 421614 | 11155420
    )
}

fn role_hash(name: &str) -> B256 {
    keccak256(name.as_bytes())
}

// ---------------------------------------------------------------------------
// Prompts
// ---------------------------------------------------------------------------

fn read_line(prompt: &str) -> Result<String> {
    print!("{prompt}");
    io::stdout().flush().context("could not flush stdout")?;
    let mut line = String::new();
    let n = io::stdin()
        .read_line(&mut line)
        .context("could not read from stdin")?;
    if n == 0 {
        bail!("input closed - use --non-interactive with environment variables for automation");
    }
    Ok(line.trim().to_string())
}

fn ask(prompt: &str, default: Option<&str>) -> Result<String> {
    loop {
        let hint = match default {
            Some(d) if !d.is_empty() => format!(" [{d}]"),
            _ => String::new(),
        };
        let answer = read_line(&format!("{prompt}{hint}: "))?;
        if answer.is_empty() {
            if let Some(d) = default {
                if !d.is_empty() {
                    return Ok(d.to_string());
                }
            }
            println!("  ! a value is required");
            continue;
        }
        return Ok(answer);
    }
}

fn ask_required(prompt: &str) -> Result<String> {
    ask(prompt, None)
}

fn ask_yn(prompt: &str, default_yes: bool) -> Result<bool> {
    loop {
        let hint = if default_yes { "Y/n" } else { "y/N" };
        let answer = read_line(&format!("{prompt} [{hint}]: "))?;
        match answer.to_ascii_lowercase().as_str() {
            "" => return Ok(default_yes),
            "y" | "yes" => return Ok(true),
            "n" | "no" => return Ok(false),
            _ => println!("  ! please answer y or n"),
        }
    }
}

fn ask_chain_id() -> Result<u64> {
    loop {
        let raw = ask_required("  Chain ID (e.g. 8453)")?;
        match raw.parse::<u64>() {
            Ok(id) if id > 0 => return Ok(id),
            _ => println!("  ! enter a positive integer chain ID"),
        }
    }
}

fn ask_secret(prompt: &str) -> Result<String> {
    print!("{prompt}");
    io::stdout().flush().context("could not flush stdout")?;
    if !io::stdin().is_terminal() {
        let mut line = String::new();
        let n = io::stdin()
            .read_line(&mut line)
            .context("could not read from stdin")?;
        if n == 0 {
            bail!("input closed - use --non-interactive with environment variables for automation");
        }
        return Ok(line.trim().to_string());
    }
    terminal::enable_raw_mode().context(
        "could not enable hidden input in this terminal; put the value in an environment variable (e.g. PRIVATE_KEY) and re-run",
    )?;
    let result = read_hidden_line();
    let _ = terminal::disable_raw_mode();
    println!();
    result
}

fn read_hidden_line() -> Result<String> {
    let mut buf = String::new();
    loop {
        match event::read().context("could not read key input")? {
            Event::Key(key) if matches!(key.kind, KeyEventKind::Press | KeyEventKind::Repeat) => {
                if key.modifiers.contains(KeyModifiers::CONTROL)
                    && matches!(key.code, KeyCode::Char('c') | KeyCode::Char('C'))
                {
                    return Err(anyhow!("cancelled"));
                }
                match key.code {
                    KeyCode::Enter => return Ok(buf),
                    KeyCode::Esc => return Err(anyhow!("cancelled")),
                    KeyCode::Backspace => {
                        if buf.pop().is_some() {
                            print!("\u{8} \u{8}");
                            let _ = io::stdout().flush();
                        }
                    }
                    KeyCode::Char(c) => {
                        buf.push(c);
                        print!("*");
                        let _ = io::stdout().flush();
                    }
                    _ => {}
                }
            }
            _ => {}
        }
    }
}

fn prompt_private_key() -> Result<(String, Address)> {
    let mut env_pending = env::var("PRIVATE_KEY")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    loop {
        if let Some(raw) = env_pending.take() {
            match parse_private_key(&raw) {
                Ok((key_hex, address)) => {
                    println!("  Found PRIVATE_KEY in environment -> {address}");
                    if ask_yn("  Use this key?", true)? {
                        return Ok((key_hex, address));
                    }
                }
                Err(e) => println!("  ! PRIVATE_KEY in environment is invalid: {e}"),
            }
        }
        let entered = ask_secret("  Private key (0x..., hidden): ")?;
        match parse_private_key(&entered) {
            Ok(pair) => return Ok(pair),
            Err(e) => println!("  ! {e}"),
        }
    }
}

async fn prompt_existing_token<P: Provider>(
    provider: &P,
    mut default: Option<Address>,
    default_note: Option<&str>,
) -> Result<Address> {
    loop {
        let hint = match (default, default_note) {
            (Some(d), Some(note)) => format!(" [{d} - {note}]"),
            (Some(d), None) => format!(" [{d}]"),
            _ => String::new(),
        };
        let answer = read_line(&format!("  Payment token ERC-20 address{hint}: "))?;
        let chosen = if answer.is_empty() {
            match default {
                Some(d) => d.to_string(),
                None => {
                    println!("  ! a token address is required on this chain");
                    continue;
                }
            }
        } else {
            answer
        };
        match parse_nonzero_address(&chosen) {
            Ok(addr) => match has_code(provider, addr).await {
                Ok(true) => {
                    println!("  [ok] Payment token is a contract on this chain: {addr}");
                    return Ok(addr);
                }
                Ok(false) => {
                    println!("  ! no contract code at {addr} on this chain - wrong address or wrong chain?");
                    if default == Some(addr) {
                        default = None;
                    }
                }
                Err(e) => {
                    println!("  ! {e}");
                    if default == Some(addr) {
                        default = None;
                    }
                }
            },
            Err(e) => println!("  ! {e}"),
        }
    }
}

async fn prompt_payment_token<P: Provider>(
    provider: &P,
    chain_id: u64,
) -> Result<(Option<Address>, bool)> {
    let env_token = env_opt("PAYMENT_TOKEN");
    if chain_id == LOCAL_CHAIN_ID {
        if let Some(raw) = env_token.as_deref() {
            match parse_nonzero_address(raw) {
                Ok(addr) => match has_code(provider, addr).await {
                    Ok(true) => {
                        if ask_yn(
                            &format!(
                                "  Use PAYMENT_TOKEN from environment ({addr}) instead of deploying MockUSDC?"
                            ),
                            true,
                        )? {
                            return Ok((Some(addr), false));
                        }
                    }
                    _ => println!(
                        "  [warn] PAYMENT_TOKEN {addr} has no code on this local chain; ignoring it."
                    ),
                },
                Err(e) => println!("  [warn] PAYMENT_TOKEN env ignored: {e}"),
            }
        }
        loop {
            println!("  [M] Deploy MockUSDC (test-only ERC-20 for local Anvil)");
            println!("  [C] Use an existing ERC-20 address on this chain");
            let choice = ask("  Token choice", Some("M"))?;
            match choice.to_ascii_lowercase().as_str() {
                "m" | "mock" | "mockusdc" => {
                    println!("  [note] MockUSDC is test-only - never use on production.");
                    return Ok((None, true));
                }
                "c" | "custom" | "existing" => {
                    let addr = prompt_existing_token(provider, None, None).await?;
                    return Ok((Some(addr), false));
                }
                _ => println!("  ! enter M or C"),
            }
        }
    }

    let builtin = known_payment_token(chain_id);
    let (mut default, mut note) = match env_token.as_deref() {
        Some(raw) => match parse_nonzero_address(raw) {
            Ok(addr) => (Some(addr), Some("PAYMENT_TOKEN env")),
            Err(e) => {
                println!("  [warn] PAYMENT_TOKEN env ignored: {e}");
                (builtin, Some("built-in USDC"))
            }
        },
        None => (builtin, Some("built-in USDC")),
    };
    if default.is_none() {
        println!("  This chain has no built-in token, so enter an ERC-20 contract address.");
    }
    if let Some(addr) = default {
        if let Some(raw) = env_token.as_deref() {
            // If env token was valid but has no code, drop it to the built-in default.
            if default == parse_nonzero_address(raw).ok()
                && !has_code(provider, addr).await.unwrap_or(false)
            {
                println!("  [warn] PAYMENT_TOKEN {addr} has no code on chain {chain_id}; falling back to built-in token.");
                default = builtin;
                note = Some("built-in USDC");
            }
        }
    }
    let addr = prompt_existing_token(provider, default, note).await?;
    Ok((Some(addr), false))
}

async fn verify_sources_prompt(plan: &Plan, python_bin: &str) {
    if plan.chain_id == LOCAL_CHAIN_ID {
        println!("  Source verification skipped: local chain 31337 has no block explorer.");
        return;
    }
    let answer = ask_yn(
        "  Verify contract sources on the block explorer now?",
        false,
    );
    let should = match answer {
        Ok(v) => v,
        Err(e) => {
            println!("  [warn] {e}");
            false
        }
    };
    if !should {
        println!(
            "  Verify later: ETHERSCAN_API_KEY=... {} script/verify_sources.py {} (from {})",
            python_bin,
            plan.chain_id,
            display_path(&plan.root)
        );
        return;
    }
    let key = match env_opt("ETHERSCAN_API_KEY") {
        Some(k) => Some(k),
        None => match ask_secret("  ETHERSCAN_API_KEY (hidden, blank = skip): ") {
            Ok(k) if !k.trim().is_empty() => Some(k),
            Ok(_) => None,
            Err(e) => {
                println!("  [warn] {e}");
                None
            }
        },
    };
    let Some(key) = key else {
        println!(
            "  Source verification skipped. Run: ETHERSCAN_API_KEY=... {} script/verify_sources.py {}",
            python_bin, plan.chain_id
        );
        return;
    };
    if !plan.root.join("script").join("verify_sources.py").is_file() {
        println!("  [warn] script/verify_sources.py not found; skipped.");
        return;
    }
    println!("  Running source verification...");
    match Command::new(python_bin)
        .arg("script/verify_sources.py")
        .arg(plan.chain_id.to_string())
        .current_dir(&plan.root)
        .env("ETHERSCAN_API_KEY", key)
        .status()
    {
        Ok(status) if status.success() => println!("  [ok] Source verification submitted."),
        Ok(status) => {
            println!("  [warn] verify_sources.py exited with {status}. You can re-run it manually.")
        }
        Err(e) => println!("  [warn] could not run {python_bin}: {e}"),
    }
}

// ---------------------------------------------------------------------------
// Deployment execution
// ---------------------------------------------------------------------------

/// Environment changes applied to the `forge` child. `None` removes an inherited variable.
fn plan_env(plan: &Plan, key_hex: &str) -> Vec<(&'static str, Option<String>)> {
    let mut vars: Vec<(&'static str, Option<String>)> = vec![
        ("PRIVATE_KEY", Some(key_hex.to_string())),
        ("ADMIN_ADDRESS", Some(plan.admin.to_string())),
        ("PAYMENT_TOKEN", plan.payment_token.map(|a| a.to_string())),
        ("VERIFIER_ADDRESS", plan.verifier.map(|a| a.to_string())),
        ("ARBITER_ADDRESS", plan.arbiter.map(|a| a.to_string())),
        ("DISPUTER_ADDRESS", plan.disputer.map(|a| a.to_string())),
        ("AUDITOR_ADDRESS", plan.auditor.map(|a| a.to_string())),
    ];
    vars.push((
        "ALLOW_MOCK_USDC",
        plan.mock_token.then(|| "true".to_string()),
    ));
    vars.push((
        "RENOUNCE_ADMIN",
        plan.renounce_admin.then(|| "true".to_string()),
    ));
    vars.push((
        "OVERWRITE_DEPLOYMENT",
        plan.overwrite.then(|| "true".to_string()),
    ));
    vars
}

fn apply_plan_env(cmd: &mut Command, plan: &Plan, key_hex: &str) {
    for (name, value) in plan_env(plan, key_hex) {
        match value {
            Some(v) => {
                cmd.env(name, v);
            }
            None => {
                cmd.env_remove(name);
            }
        }
    }
}

fn run_forge(
    root: &Path,
    forge_bin: &str,
    plan: &Plan,
    key_hex: &str,
    broadcast: bool,
) -> Result<()> {
    let mut cmd = Command::new(forge_bin);
    cmd.current_dir(root)
        .arg("script")
        .arg("script/Deploy.s.sol")
        .arg("--rpc-url")
        .arg(&plan.rpc_url);
    if broadcast {
        cmd.arg("--broadcast");
    }
    apply_plan_env(&mut cmd, plan, key_hex);
    let status = cmd.status().with_context(|| {
        format!("failed to run `{forge_bin}`; is Foundry installed and on PATH?")
    })?;
    if !status.success() {
        if broadcast {
            bail!(
                "`forge script --broadcast` failed (exit {status}). Some transactions may already be mined - inspect the output and chain state before retrying."
            );
        }
        bail!("deployment simulation failed (exit {status}). Nothing was broadcast.");
    }
    Ok(())
}

async fn post_deploy(plan: &Plan, python_bin: &str, interactive: bool) -> Result<()> {
    println!("\n[6/6] Verify deployment");
    let provider = connect_provider(&plan.rpc_url)?;
    let deployments_dir = plan.root.join("deployments");
    let dep_path = deployments_dir.join(format!("{}.json", plan.chain_id));
    let dep = load_deployment(&deployments_dir, plan.chain_id).with_context(|| {
        format!(
            "could not read deployment descriptor at {} (forge script succeeded?)",
            display_path(&dep_path)
        )
    })?;
    let contracts = dep.contracts()?;
    let raw_text = std::fs::read_to_string(&dep_path)
        .with_context(|| format!("could not read {}", display_path(&dep_path)))?;
    let raw: serde_json::Value = serde_json::from_str(&raw_text)
        .with_context(|| format!("invalid JSON in {}", display_path(&dep_path)))?;
    let vault_raw = raw
        .get("royaltyVault")
        .and_then(|v| v.as_str())
        .ok_or_else(|| anyhow!("descriptor is missing royaltyVault"))?;
    let vault: Address = vault_raw
        .parse()
        .map_err(|e| anyhow!("invalid royaltyVault address in descriptor: {e}"))?;
    if let Some(desc_admin) = raw
        .get("admin")
        .and_then(|v| v.as_str())
        .and_then(|s| s.parse::<Address>().ok())
    {
        if desc_admin != plan.admin {
            bail!(
                "descriptor admin {desc_admin} does not match configured admin {}",
                plan.admin
            );
        }
    } else {
        println!("  [warn] descriptor has no readable admin field");
    }

    println!("  Descriptor: {}", display_path(&dep_path));
    let entries = [
        ("WorkRegistry", contracts.work),
        ("LicenseRegistry", contracts.license),
        ("ModelRegistry", contracts.model),
        ("RoyaltyVault", vault),
    ];
    let mut all_code = true;
    for (name, addr) in entries {
        match provider.get_code_at(addr).await {
            Ok(code) if !code.is_empty() => {
                println!("  [ok] {name:<16} {addr}  ({} bytes)", code.len());
            }
            Ok(_) => {
                all_code = false;
                println!("  [fail] {name:<16} {addr}  no code on chain");
            }
            Err(e) => {
                all_code = false;
                println!("  [fail] {name:<16} {addr}  eth_getCode failed: {e}");
            }
        }
    }
    if !all_code {
        bail!(
            "deployment descriptor exists but not every contract has code on chain - check the RPC endpoint and deployment logs"
        );
    }

    println!("  Role checks:");
    let default_admin = B256::ZERO;
    let admin_expected = !plan.renounce_admin;
    let holder = |opt: Option<Address>| opt.unwrap_or(plan.admin);
    let checks: [(&str, Address, &str, B256, Address, bool); 8] = [
        (
            "WorkRegistry",
            contracts.work,
            "DEFAULT_ADMIN_ROLE",
            default_admin,
            plan.admin,
            admin_expected,
        ),
        (
            "WorkRegistry",
            contracts.work,
            "VERIFIER_ROLE",
            role_hash("VERIFIER_ROLE"),
            holder(plan.verifier),
            true,
        ),
        (
            "WorkRegistry",
            contracts.work,
            "ARBITER_ROLE",
            role_hash("ARBITER_ROLE"),
            holder(plan.arbiter),
            true,
        ),
        (
            "LicenseRegistry",
            contracts.license,
            "DEFAULT_ADMIN_ROLE",
            default_admin,
            plan.admin,
            admin_expected,
        ),
        (
            "LicenseRegistry",
            contracts.license,
            "DISPUTER_ROLE",
            role_hash("DISPUTER_ROLE"),
            holder(plan.disputer),
            true,
        ),
        (
            "LicenseRegistry",
            contracts.license,
            "ARBITER_ROLE",
            role_hash("ARBITER_ROLE"),
            holder(plan.arbiter),
            true,
        ),
        (
            "ModelRegistry",
            contracts.model,
            "DEFAULT_ADMIN_ROLE",
            default_admin,
            plan.admin,
            admin_expected,
        ),
        (
            "ModelRegistry",
            contracts.model,
            "AUDITOR_ROLE",
            role_hash("AUDITOR_ROLE"),
            holder(plan.auditor),
            true,
        ),
    ];
    let mut roles_ok = true;
    for (contract, address, role_name, role, account, expected) in checks {
        let access = IAccessControl::new(address, &provider);
        match access.hasRole(role, account).call().await {
            Ok(actual) => {
                let ok = actual == expected;
                if !ok {
                    roles_ok = false;
                }
                println!(
                    "    {} {contract:<15} {role_name:<20} holder={account}  expected={expected} actual={actual}",
                    if ok { "[ok]" } else { "[FAIL]" }
                );
            }
            Err(e) => {
                roles_ok = false;
                println!("    [FAIL] {contract} {role_name}: hasRole call failed: {e}");
            }
        }
    }
    if !roles_ok {
        bail!("one or more on-chain role checks failed or mismatched the requested configuration - inspect before using this deployment");
    }
    println!("  [ok] Contract code and expected role assignments verified.");

    if interactive {
        verify_sources_prompt(plan, python_bin).await;
    } else {
        println!(
            "  Source verification: run ETHERSCAN_API_KEY=... {} script/verify_sources.py {} (from {})",
            python_bin,
            plan.chain_id,
            display_path(&plan.root)
        );
    }

    print_next_steps(plan);
    Ok(())
}

fn print_next_steps(plan: &Plan) {
    let deployments_dir = display_path(&plan.root.join("deployments"));
    println!("\nNext steps");
    println!(
        "  1. Publish or commit {}/{} so others can use this deployment.",
        deployments_dir, plan.chain_id
    );
    println!("  2. Inspect with the read-only tools:");
    println!(
        "       registry-cli --rpc-url {} --deployments-dir {} manifest {} 1",
        plan.rpc_url, deployments_dir, plan.chain_id
    );
    println!(
        "       registry-tui {} --rpc-url {} --deployments-dir {}",
        plan.chain_id, plan.rpc_url, deployments_dir
    );
    println!(
        "  3. Verify sources any time: ETHERSCAN_API_KEY=... python3 script/verify_sources.py {} (from {})",
        plan.chain_id,
        display_path(&plan.root)
    );
    if plan.admin == plan.deployer
        && plan.verifier.is_none()
        && plan.arbiter.is_none()
        && plan.disputer.is_none()
        && plan.auditor.is_none()
        && !plan.renounce_admin
    {
        println!("  4. Admin and all roles remain with the deployer. Move them to a multisig before production.");
    }
    if plan.mock_token {
        println!("  [!] MockUSDC is test-only - do not use this deployment for production.");
    }
    println!("  [!] These contracts are not independently audited - see SECURITY.md before real funds or rights.");
    println!("  Docs: README.md (Deploying it yourself), docs/FEATURES.md, docs/video/README.md");
}

// ---------------------------------------------------------------------------
// Parsing & formatting helpers
// ---------------------------------------------------------------------------

fn env_opt(name: &str) -> Option<String> {
    env::var(name)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn parse_bool_value(value: Option<&str>) -> bool {
    match value {
        Some(v) => v.eq_ignore_ascii_case("true") || v == "1",
        None => false,
    }
}

fn env_bool(name: &str) -> bool {
    parse_bool_value(env_opt(name).as_deref())
}

fn parse_optional_env_address(name: &str) -> Result<Option<Address>> {
    match env_opt(name) {
        None => Ok(None),
        Some(raw) => {
            let addr: Address = raw
                .parse()
                .map_err(|e| anyhow!("{name} is not a valid address: {e}"))?;
            if addr == Address::ZERO {
                bail!("{name} must not be zero");
            }
            Ok(Some(addr))
        }
    }
}

fn parse_nonzero_address(raw: &str) -> Result<Address> {
    let trimmed = raw.trim();
    let addr: Address = trimmed
        .parse()
        .map_err(|_| anyhow!("invalid address '{trimmed}' (expected 0x + 40 hex characters)"))?;
    if addr == Address::ZERO {
        bail!("address must not be zero");
    }
    Ok(addr)
}

fn parse_private_key(raw: &str) -> Result<(String, Address)> {
    let trimmed = raw.trim();
    let hex_part = trimmed
        .strip_prefix("0x")
        .or_else(|| trimmed.strip_prefix("0X"))
        .unwrap_or(trimmed);
    if hex_part.is_empty() {
        bail!("private key is empty");
    }
    let bytes = B256::from_str(hex_part)
        .map_err(|_| anyhow!("private key must be exactly 64 hex characters"))?;
    let signer = PrivateKeySigner::from_bytes(&bytes)
        .map_err(|_| anyhow!("not a valid secp256k1 private key"))?;
    Ok((
        format!("0x{}", hex_part.to_ascii_lowercase()),
        signer.address(),
    ))
}

fn format_native_balance(wei: U256) -> String {
    let one = U256::from(WEI_PER_NATIVE);
    let whole = wei / one;
    let remainder = wei % one;
    let frac = (remainder * U256::from(10_000u64)) / one;
    format!(
        "{}.{:04} native ({wei} wei)",
        whole,
        frac.saturating_to::<u64>()
    )
}

fn print_plan(plan: &Plan) {
    println!();
    println!("  Deployment plan");
    println!("  ------------------------------------------------------------");
    println!("  Project root    {}", display_path(&plan.root));
    println!(
        "  Network         {} (chain {}) {}",
        plan.network_label,
        plan.chain_id,
        if plan.is_testnet {
            "[test/local]"
        } else {
            "[LIVE]"
        }
    );
    println!("  RPC URL         {}", plan.rpc_url);
    println!(
        "  Deployer        {}  ({})",
        plan.deployer,
        format_native_balance(plan.balance)
    );
    println!("  Admin           {}", plan.admin);
    match plan.payment_token {
        Some(addr) => println!(
            "  Payment token   {}{}",
            addr,
            if known_payment_token(plan.chain_id) == Some(addr) {
                " (built-in USDC)"
            } else {
                ""
            }
        ),
        None => println!("  Payment token   MockUSDC (deployed by script; TEST ONLY)"),
    }
    let opt_addr = |a: Option<Address>| {
        a.map(|x| x.to_string())
            .unwrap_or_else(|| "(admin keeps)".to_string())
    };
    println!(
        "  Handover        verifier={} arbiter={} disputer={} auditor={}",
        opt_addr(plan.verifier),
        opt_addr(plan.arbiter),
        opt_addr(plan.disputer),
        opt_addr(plan.auditor)
    );
    println!("  Renounce admin  {}", yes_no(plan.renounce_admin));
    println!("  Overwrite desc. {}", yes_no(plan.overwrite));
    println!(
        "  Descriptor      {}",
        display_path(
            &plan
                .root
                .join("deployments")
                .join(format!("{}.json", plan.chain_id))
        )
    );
    if !plan.is_testnet {
        println!("  [!] Live network: real funds and rights will be used.");
    }
    if plan.admin == plan.deployer
        && plan.verifier.is_none()
        && plan.arbiter.is_none()
        && plan.disputer.is_none()
        && plan.auditor.is_none()
        && !plan.renounce_admin
    {
        println!("  [note] Admin == deployer and no roles handed over: deployer keeps all roles.");
    }
    if plan.mock_token {
        println!("  [!] MockUSDC is test-only - never use on production.");
    }
}

fn yes_no(value: bool) -> &'static str {
    if value {
        "yes"
    } else {
        "no"
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn addr(hex: &str) -> Address {
        hex.parse().unwrap()
    }

    fn test_plan() -> Plan {
        let deployer = addr("0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266");
        Plan {
            root: PathBuf::from("."),
            chain_id: 31337,
            network_label: "Local Anvil".to_string(),
            is_testnet: true,
            rpc_url: "http://127.0.0.1:8545".to_string(),
            deployer,
            admin: deployer,
            payment_token: None,
            mock_token: true,
            verifier: None,
            arbiter: None,
            disputer: None,
            auditor: None,
            renounce_admin: false,
            overwrite: false,
            balance: U256::from(1_000_000_000_000_000_000u64),
        }
    }

    #[test]
    fn parses_private_key_and_derives_address() {
        let key = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80";
        let (hex, address) = parse_private_key(key).unwrap();
        assert_eq!(hex, key);
        assert_eq!(address, addr("0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266"));

        // also accepts an unprefixed key
        let (hex2, address2) = parse_private_key(&key[2..]).unwrap();
        assert_eq!(hex2, key);
        assert_eq!(address2, address);
    }

    #[test]
    fn rejects_bad_private_keys() {
        assert!(parse_private_key("").is_err());
        assert!(parse_private_key("0x1234").is_err());
        assert!(parse_private_key("zzzz").is_err());
        assert!(parse_private_key(&"00".repeat(32)).is_err());
    }

    #[test]
    fn parses_addresses_and_rejects_zero() {
        assert_eq!(
            parse_nonzero_address("0x0000000000000000000000000000000000000001").unwrap(),
            addr("0x0000000000000000000000000000000000000001")
        );
        assert!(parse_nonzero_address("0x0000000000000000000000000000000000000000").is_err());
        assert!(parse_nonzero_address("not-an-address").is_err());
        assert!(parse_nonzero_address("").is_err());
    }

    #[test]
    fn formats_native_balance() {
        assert_eq!(format_native_balance(U256::ZERO), "0.0000 native (0 wei)");
        assert_eq!(
            format_native_balance(U256::from(1_500_000_000_000_000_000u64)),
            "1.5000 native (1500000000000000000 wei)"
        );
        assert_eq!(
            format_native_balance(U256::from(1_000_000_000_000_000_000u64)),
            "1.0000 native (1000000000000000000 wei)"
        );
    }

    #[test]
    fn known_tokens_match_deploy_script_defaults() {
        let expected = [
            (10u64, "0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85"),
            (8453, "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913"),
            (42161, "0xaf88d065e77c8cC2239327C5EDb3A432268e5831"),
            (84532, "0x036CbD53842c5426634e7929541eC2318f3dCF7e"),
        ];
        let deploy_path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../script/Deploy.s.sol");
        let deploy_src = std::fs::read_to_string(&deploy_path)
            .unwrap_or_else(|e| panic!("cannot read {}: {e}", deploy_path.display()));
        for (chain, address) in expected {
            assert_eq!(known_payment_token(chain), Some(addr(address)));
            assert!(
                deploy_src.contains(address),
                "Deploy.s.sol is missing built-in token {address} for chain {chain}"
            );
        }
        assert_eq!(known_payment_token(31337), None);
        assert_eq!(known_payment_token(1), None);
    }

    #[test]
    fn env_bool_is_case_insensitive_for_true_and_one() {
        for truthy in [Some("true"), Some("TRUE"), Some("True"), Some("1")] {
            assert!(parse_bool_value(truthy));
        }
        for falsy in [
            None,
            Some("false"),
            Some("0"),
            Some(""),
            Some("yes"),
            Some("2"),
        ] {
            assert!(!parse_bool_value(falsy));
        }
    }

    #[test]
    fn network_helpers_cover_known_and_custom_chains() {
        assert_eq!(network_label_for(8453), "Base");
        assert_eq!(network_label_for(84532), "Base Sepolia");
        assert_eq!(network_label_for(10), "OP Mainnet");
        assert_eq!(network_label_for(42161), "Arbitrum One");
        assert_eq!(network_label_for(31337), "Local Anvil");
        assert_eq!(network_label_for(999), "Custom chain 999");
        assert!(is_testnet_chain(31337));
        assert!(is_testnet_chain(84532));
        assert!(!is_testnet_chain(8453));
        assert!(!is_testnet_chain(999));
        assert_eq!(default_rpc_for(8453), Some("https://mainnet.base.org"));
        assert_eq!(default_rpc_for(999), None);
    }

    #[test]
    fn plan_env_sets_mock_and_removes_inherited_vars() {
        let plan = test_plan();
        let envs = plan_env(&plan, "0xdeadbeef");
        let get = |name: &str| {
            envs.iter()
                .find(|(k, _)| *k == name)
                .map(|(_, v)| v.clone())
        };
        assert_eq!(get("PRIVATE_KEY"), Some(Some("0xdeadbeef".to_string())));
        assert_eq!(get("ADMIN_ADDRESS"), Some(Some(plan.admin.to_string())));
        assert_eq!(get("PAYMENT_TOKEN"), Some(None));
        assert_eq!(get("ALLOW_MOCK_USDC"), Some(Some("true".to_string())));
        assert_eq!(get("RENOUNCE_ADMIN"), Some(None));
        assert_eq!(get("OVERWRITE_DEPLOYMENT"), Some(None));
        assert_eq!(get("VERIFIER_ADDRESS"), Some(None));
        assert_eq!(get("ARBITER_ADDRESS"), Some(None));
        assert_eq!(get("DISPUTER_ADDRESS"), Some(None));
        assert_eq!(get("AUDITOR_ADDRESS"), Some(None));
    }

    #[test]
    fn plan_env_encodes_token_handover_and_renounce() {
        let mut plan = test_plan();
        plan.chain_id = 8453;
        plan.network_label = "Base".to_string();
        plan.is_testnet = false;
        plan.mock_token = false;
        plan.payment_token = known_payment_token(8453);
        plan.verifier = Some(addr("0x00000000000000000000000000000000000000a1"));
        plan.arbiter = Some(addr("0x00000000000000000000000000000000000000a2"));
        plan.disputer = Some(addr("0x00000000000000000000000000000000000000a3"));
        plan.auditor = Some(addr("0x00000000000000000000000000000000000000a4"));
        plan.renounce_admin = true;
        plan.overwrite = true;
        let envs = plan_env(&plan, "0xdeadbeef");
        let get = |name: &str| {
            envs.iter()
                .find(|(k, _)| *k == name)
                .map(|(_, v)| v.clone())
        };
        assert_eq!(
            get("PAYMENT_TOKEN"),
            Some(Some(known_payment_token(8453).unwrap().to_string()))
        );
        assert_eq!(get("ALLOW_MOCK_USDC"), Some(None));
        for (name, value) in [
            ("VERIFIER_ADDRESS", plan.verifier.unwrap()),
            ("ARBITER_ADDRESS", plan.arbiter.unwrap()),
            ("DISPUTER_ADDRESS", plan.disputer.unwrap()),
            ("AUDITOR_ADDRESS", plan.auditor.unwrap()),
        ] {
            assert_eq!(get(name), Some(Some(value.to_string())));
        }
        assert_eq!(get("RENOUNCE_ADMIN"), Some(Some("true".to_string())));
        assert_eq!(get("OVERWRITE_DEPLOYMENT"), Some(Some("true".to_string())));
    }

    #[test]
    fn descriptor_backup_restores_absent_and_existing_files() {
        let dir = std::env::temp_dir().join(format!("ailr-setup-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("31337.json");

        // absent before -> restore removes simulated file
        let backup = DescriptorBackup::capture(&path).unwrap();
        std::fs::write(&path, b"simulated").unwrap();
        backup.restore().unwrap();
        assert!(!path.exists());

        // existing before -> restore brings back original content
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(&path, b"original").unwrap();
        let backup = DescriptorBackup::capture(&path).unwrap();
        std::fs::write(&path, b"new").unwrap();
        backup.restore().unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), b"original");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn display_path_strips_windows_verbatim_prefix_only() {
        assert_eq!(display_path(Path::new("/tmp/ailr")), "/tmp/ailr");
    }

    #[test]
    fn role_hash_matches_access_control_names() {
        assert_eq!(role_hash("VERIFIER_ROLE"), keccak256(b"VERIFIER_ROLE"));
        assert_eq!(role_hash("AUDITOR_ROLE"), keccak256(b"AUDITOR_ROLE"));
        assert_ne!(role_hash("ARBITER_ROLE"), keccak256(b"DISPUTER_ROLE"));
    }
}
