//! Async RPC worker for the registry TUI.
//!
//! The TUI keeps all network I/O in a single background task. The UI thread only
//! exchanges [`Request`] and [`Response`] values over tokio channels, so every
//! navigation/render step stays synchronous and testable.

use std::path::PathBuf;

use alloy_primitives::U256;
use alloy_provider::{Provider, ProviderBuilder};
use anyhow::{anyhow, bail, Context, Result};
use tokio::sync::mpsc;

use super::model::{fmt_ts, fmt_ts_or, short_hex, Detail, Tab};
use crate::{
    check_endpoint, status_name, Contracts, ILicenseRegistry, IModelRegistry, IWorkRegistry,
    GRANT_STATUS, OFFER_STATUS, WORK_STATUS,
};

/// Deployment descriptor directory + resolved endpoint used to start the worker.
#[derive(Debug, Clone)]
pub struct WorkerConfig {
    pub chain_id: u64,
    pub deployments_dir: PathBuf,
    pub rpc_url: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Request {
    /// (Re)check the endpoint and fetch registry totals.
    Connect,
    /// Fetch one item detail for `tab`.
    Fetch { tab: Tab, id: u64 },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Counts {
    pub works: u64,
    pub grants: u64,
    pub offers: u64,
    pub manifests: u64,
}

impl Counts {
    pub fn for_tab(&self, tab: Tab) -> u64 {
        match tab {
            Tab::Works => self.works,
            Tab::Grants => self.grants,
            Tab::Offers => self.offers,
            Tab::Manifests => self.manifests,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Response {
    ConnectionFailed(String),
    Counts(Counts),
    Item {
        tab: Tab,
        id: u64,
        result: std::result::Result<Detail, String>,
    },
}

/// Spawn the RPC worker and return the request/response channels.
pub fn spawn(cfg: WorkerConfig) -> (mpsc::Sender<Request>, mpsc::Receiver<Response>) {
    let (req_tx, mut req_rx) = mpsc::channel::<Request>(64);
    let (resp_tx, resp_rx) = mpsc::channel::<Response>(256);
    tokio::spawn(async move {
        worker(cfg, &mut req_rx, &resp_tx).await;
    });
    (req_tx, resp_rx)
}

async fn worker(
    cfg: WorkerConfig,
    req_rx: &mut mpsc::Receiver<Request>,
    resp_tx: &mpsc::Sender<Response>,
) {
    // Keep the worker alive even when startup/config/RPC errors occur: every
    // request re-reads the descriptor/config so pressing `r` (Connect) can recover
    // after the user fixes a descriptor or RPC URL.
    while let Some(request) = req_rx.recv().await {
        let response = handle_request(&cfg, request).await;
        if resp_tx.send(response).await.is_err() {
            break;
        }
    }
}

async fn handle_request(cfg: &WorkerConfig, request: Request) -> Response {
    match request {
        Request::Connect => connect_from_config(cfg).await,
        Request::Fetch { tab, id } => {
            let result = fetch_from_config(cfg, tab, id)
                .await
                .map_err(|err| format!("{err:#}"));
            Response::Item { tab, id, result }
        }
    }
}

async fn connect_from_config(cfg: &WorkerConfig) -> Response {
    let deployment = match crate::load_deployment(&cfg.deployments_dir, cfg.chain_id) {
        Ok(deployment) => deployment,
        Err(err) => return Response::ConnectionFailed(format!("{err:#}")),
    };
    let contracts = match deployment.contracts() {
        Ok(contracts) => contracts,
        Err(err) => return Response::ConnectionFailed(format!("{err:#}")),
    };
    let url = match cfg.rpc_url.parse() {
        Ok(url) => url,
        Err(err) => {
            return Response::ConnectionFailed(format!("invalid RPC URL '{}': {err}", cfg.rpc_url));
        }
    };
    let provider = ProviderBuilder::new().connect_http(url);
    connect(&provider, cfg.chain_id, &contracts).await
}

async fn fetch_from_config(cfg: &WorkerConfig, tab: Tab, id: u64) -> Result<Detail> {
    let deployment = crate::load_deployment(&cfg.deployments_dir, cfg.chain_id)?;
    let contracts = deployment.contracts()?;
    let url = cfg
        .rpc_url
        .parse()
        .map_err(|err| anyhow!("invalid RPC URL '{}': {err}", cfg.rpc_url))?;
    let provider = ProviderBuilder::new().connect_http(url);
    match tab {
        Tab::Works => fetch_work(&provider, &contracts, id).await,
        Tab::Grants => fetch_grant(&provider, &contracts, id).await,
        Tab::Offers => fetch_offer(&provider, &contracts, id).await,
        Tab::Manifests => fetch_manifest(&provider, &contracts, id).await,
    }
}

async fn connect<P: Provider>(provider: &P, chain_id: u64, contracts: &Contracts) -> Response {
    let checks = [
        ("workRegistry", contracts.work),
        ("licenseRegistry", contracts.license),
        ("modelRegistry", contracts.model),
    ];
    if let Err(err) = check_endpoint(provider, chain_id, &checks).await {
        return Response::ConnectionFailed(format!("{err:#}"));
    }
    match fetch_counts(provider, contracts).await {
        Ok(counts) => Response::Counts(counts),
        Err(err) => Response::ConnectionFailed(format!("{err:#}")),
    }
}

async fn fetch_counts<P: Provider>(provider: &P, contracts: &Contracts) -> Result<Counts> {
    let works = IWorkRegistry::new(contracts.work, provider)
        .totalClaims()
        .call()
        .await
        .context("totalClaims failed")?;
    let grants = ILicenseRegistry::new(contracts.license, provider)
        .totalGrants()
        .call()
        .await
        .context("totalGrants failed")?;
    let offers = ILicenseRegistry::new(contracts.license, provider)
        .totalOffers()
        .call()
        .await
        .context("totalOffers failed")?;
    let manifests = IModelRegistry::new(contracts.model, provider)
        .totalManifests()
        .call()
        .await
        .context("totalManifests failed")?;
    Ok(Counts {
        works: works.saturating_to::<u64>(),
        grants: grants.saturating_to::<u64>(),
        offers: offers.saturating_to::<u64>(),
        manifests: manifests.saturating_to::<u64>(),
    })
}

async fn fetch_work<P: Provider>(provider: &P, contracts: &Contracts, id: u64) -> Result<Detail> {
    let w = IWorkRegistry::new(contracts.work, provider)
        .getWork(U256::from(id))
        .call()
        .await
        .with_context(|| format!("getWork({id}) failed"))?;
    let status = status_name(&WORK_STATUS, w.status);
    let claimant = w.claimant.to_string();
    let rows = vec![
        ("claimant".to_string(), claimant.clone()),
        ("status".to_string(), format!("{} ({})", status, w.status)),
        ("contentHash".to_string(), w.contentHash.to_string()),
        ("metadataURI".to_string(), w.metadataURI.clone()),
        ("attestationUid".to_string(), w.verificationUid.to_string()),
        ("claimedAt".to_string(), fmt_ts(w.claimedAt)),
        ("verifiedAt".to_string(), fmt_ts(w.verifiedAt)),
        (
            "terminatedAt".to_string(),
            fmt_ts_or(w.terminatedAt, "(not terminated)"),
        ),
    ];
    Ok(Detail {
        title: format!("Work #{id}"),
        summary: format!("{}  {}", status, short_hex(&claimant)),
        rows,
        notes: Vec::new(),
    })
}

async fn fetch_grant<P: Provider>(provider: &P, contracts: &Contracts, id: u64) -> Result<Detail> {
    let license = ILicenseRegistry::new(contracts.license, provider);
    let exists = license
        .exists(U256::from(id))
        .call()
        .await
        .with_context(|| format!("exists({id}) failed"))?;
    if !exists {
        bail!("grant #{id} does not exist");
    }
    let g = license
        .grantOf(U256::from(id))
        .call()
        .await
        .with_context(|| format!("grantOf({id}) failed"))?;
    let holder = license
        .ownerOf(U256::from(id))
        .call()
        .await
        .with_context(|| format!("ownerOf({id}) failed"))?
        .to_string();
    let active = license
        .isActive(U256::from(id))
        .call()
        .await
        .with_context(|| format!("isActive({id}) failed"))?;
    let status = status_name(&GRANT_STATUS, g.status);
    let rows = vec![
        ("status".to_string(), format!("{} ({})", status, g.status)),
        ("active".to_string(), active.to_string()),
        ("holder".to_string(), holder.clone()),
        ("grantor".to_string(), g.grantor.to_string()),
        ("beneficiary".to_string(), g.beneficiary.to_string()),
        ("transferable".to_string(), g.transferable.to_string()),
        ("exclusive".to_string(), g.exclusive.to_string()),
        ("workId".to_string(), g.workId.to_string()),
        ("worksRoot".to_string(), g.worksRoot.to_string()),
        ("deedHash".to_string(), g.deedHash.to_string()),
        ("scopeHash".to_string(), g.scopeHash.to_string()),
        ("validFrom".to_string(), fmt_ts(g.validFrom)),
        ("validTo".to_string(), fmt_ts_or(g.validTo, "(perpetual)")),
        ("mintedAt".to_string(), fmt_ts(g.mintedAt)),
        ("revokedAt".to_string(), fmt_ts_or(g.revokedAt, "(never)")),
        (
            "supersededBy".to_string(),
            if g.supersededBy.is_zero() {
                "(none)".to_string()
            } else {
                g.supersededBy.to_string()
            },
        ),
    ];
    Ok(Detail {
        title: format!("Grant #{id}"),
        summary: format!(
            "{}  {}  {}",
            status,
            if active { "active" } else { "inactive" },
            short_hex(&holder)
        ),
        rows,
        notes: Vec::new(),
    })
}

async fn fetch_offer<P: Provider>(provider: &P, contracts: &Contracts, id: u64) -> Result<Detail> {
    let o = ILicenseRegistry::new(contracts.license, provider)
        .offerOf(U256::from(id))
        .call()
        .await
        .with_context(|| format!("offerOf({id}) failed"))?;
    if o.status == 0 {
        bail!("offer #{id} does not exist");
    }
    let status = status_name(&OFFER_STATUS, o.status);
    let rows = vec![
        ("status".to_string(), format!("{} ({})", status, o.status)),
        ("grantor".to_string(), o.grantor.to_string()),
        ("beneficiary".to_string(), o.beneficiary.to_string()),
        (
            "price".to_string(),
            format!("{} (token {})", o.price, o.token),
        ),
        ("workId".to_string(), o.workId.to_string()),
        ("worksRoot".to_string(), o.worksRoot.to_string()),
        ("deedHash".to_string(), o.deedHash.to_string()),
        ("scopeHash".to_string(), o.scopeHash.to_string()),
        ("transferable".to_string(), o.transferable.to_string()),
        ("exclusive".to_string(), o.exclusive.to_string()),
        ("licenseValidFrom".to_string(), fmt_ts(o.licenseValidFrom)),
        (
            "licenseValidTo".to_string(),
            fmt_ts_or(o.licenseValidTo, "(perpetual)"),
        ),
        (
            "offerExpiresAt".to_string(),
            fmt_ts_or(o.offerExpiresAt, "(never)"),
        ),
        ("acceptedBy".to_string(), o.acceptedBy.to_string()),
        (
            "grantTokenId".to_string(),
            if o.acceptedGrantTokenId.is_zero() {
                "(none)".to_string()
            } else {
                o.acceptedGrantTokenId.to_string()
            },
        ),
    ];
    Ok(Detail {
        title: format!("Offer #{id}"),
        summary: format!("{}  price={}", status, o.price),
        rows,
        notes: Vec::new(),
    })
}

async fn fetch_manifest<P: Provider>(
    provider: &P,
    contracts: &Contracts,
    id: u64,
) -> Result<Detail> {
    let model = IModelRegistry::new(contracts.model, provider);
    let license = ILicenseRegistry::new(contracts.license, provider);
    let m = model
        .getManifest(U256::from(id))
        .call()
        .await
        .with_context(|| format!("getManifest({id}) failed"))?;
    let tokens = model
        .linkedLicenses(U256::from(id))
        .call()
        .await
        .with_context(|| format!("linkedLicenses({id}) failed"))?;
    let coverage_valid = model
        .isCoverageValid(U256::from(id))
        .call()
        .await
        .with_context(|| format!("isCoverageValid({id}) failed"))?;

    let rows = vec![
        ("operator".to_string(), m.operator.to_string()),
        ("manifestHash".to_string(), m.manifestHash.to_string()),
        ("manifestURI".to_string(), m.manifestURI.clone()),
        ("publishedAt".to_string(), fmt_ts(m.publishedAt)),
        ("active".to_string(), m.active.to_string()),
        (
            "coverageUid".to_string(),
            if m.coverageUid.is_zero() {
                "(none)".to_string()
            } else {
                m.coverageUid.to_string()
            },
        ),
        ("coverageValid".to_string(), coverage_valid.to_string()),
    ];

    let mut notes = Vec::new();
    for token in &tokens {
        let g = license
            .grantOf(*token)
            .call()
            .await
            .with_context(|| format!("grantOf({token}) failed"))?;
        let active = license
            .isActive(*token)
            .call()
            .await
            .with_context(|| format!("isActive({token}) failed"))?;
        let exists = license
            .exists(*token)
            .call()
            .await
            .with_context(|| format!("exists({token}) failed"))?;
        let holder = if exists {
            license
                .ownerOf(*token)
                .call()
                .await
                .with_context(|| format!("ownerOf({token}) failed"))?
                .to_string()
        } else {
            "(none)".to_string()
        };
        let live = license
            .isAuthorizedUser(*token, m.operator)
            .call()
            .await
            .with_context(|| format!("isAuthorizedUser({token}, operator) failed"))?;
        notes.push(format!(
            "#{}  {}  active={}  holder={}  workId={}  live-for-operator={}",
            token,
            status_name(&GRANT_STATUS, g.status),
            active,
            short_hex(&holder),
            g.workId,
            live
        ));
    }

    Ok(Detail {
        title: format!("Manifest #{id}"),
        summary: format!(
            "{}  licenses={}",
            if m.active { "active" } else { "inactive" },
            tokens.len()
        ),
        rows,
        notes,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tui::model::Tab;

    #[tokio::test]
    async fn worker_stays_alive_after_config_error_and_retries() {
        let missing = std::env::temp_dir().join(format!(
            "ailr-tui-missing-deployment-{}",
            std::process::id()
        ));
        let cfg = WorkerConfig {
            chain_id: 999_999,
            deployments_dir: missing,
            rpc_url: "not a valid url".to_string(),
        };
        let (tx, mut rx) = spawn(cfg);

        tx.send(Request::Connect).await.unwrap();
        let first = rx.recv().await.unwrap();
        assert!(matches!(first, Response::ConnectionFailed(_)));

        // The worker must still be alive after the startup error and answer a retry.
        tx.send(Request::Connect).await.unwrap();
        let second = rx.recv().await.unwrap();
        assert!(matches!(second, Response::ConnectionFailed(_)));

        tx.send(Request::Fetch {
            tab: Tab::Works,
            id: 1,
        })
        .await
        .unwrap();
        let third = rx.recv().await.unwrap();
        assert!(matches!(third, Response::Item { result: Err(_), .. }));
    }
}
