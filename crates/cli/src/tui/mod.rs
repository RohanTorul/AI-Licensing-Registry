//! `registry-tui` — read-only terminal UI for inspecting a deployed Open AI
//! Licensing Registry.
//!
//! Usage:
//!   registry-tui [CHAIN_ID] [--rpc-url $RPC_URL] [--deployments-dir deployments]
//!
//! The UI reads `deployments/<chainId>.json`, checks that the RPC endpoint serves
//! that chain and that every registry address holds contract code, then browses
//! works, grants, offers and manifests. It never sends transactions.

use std::path::PathBuf;
use std::time::Duration;

use anyhow::{Context, Result};
use clap::Parser;
use ratatui::crossterm::event::{self, Event, KeyEventKind};
use ratatui::DefaultTerminal;
use tokio::sync::mpsc;

use crate::{load_deployment, resolve_rpc};
use model::{App, Connection};
use worker::{Request, Response, WorkerConfig};

mod model;
mod ui;
mod worker;

#[derive(Parser)]
#[command(
    name = "registry-tui",
    version,
    about = "Read-only terminal UI for inspecting an Open AI Licensing Registry deployment"
)]
struct Args {
    /// Chain id of deployments/<chainId>.json (defaults to 31337; or set CHAIN_ID)
    #[arg(value_name = "CHAIN_ID", env = "CHAIN_ID")]
    chain_id: Option<u64>,

    /// RPC endpoint (or set RPC_URL). Defaults to http://127.0.0.1:8545 on chain 31337.
    #[arg(long, env = "RPC_URL")]
    rpc_url: Option<String>,

    /// Directory containing <chainId>.json deployment descriptors.
    #[arg(long, default_value = "deployments")]
    deployments_dir: PathBuf,
}

/// Entry point for the `registry-tui` binary.
pub async fn run() -> Result<()> {
    let args = Args::parse();
    let chain_id = args.chain_id.unwrap_or(31337);

    // Validate the deployment descriptor and RPC configuration before taking over
    // the terminal, so configuration errors print normally.
    let deployment = load_deployment(&args.deployments_dir, chain_id).with_context(|| {
        format!(
            "run `registry-cli setup --root <repo>` to deploy an instance and create deployments/{chain_id}.json, or pass --deployments-dir"
        )
    })?;
    deployment.contracts()?;
    let rpc_url = resolve_rpc(args.rpc_url.clone(), chain_id)?;

    let worker_cfg = WorkerConfig {
        chain_id,
        deployments_dir: args.deployments_dir.clone(),
        rpc_url: rpc_url.clone(),
    };
    let (req_tx, resp_rx) = worker::spawn(worker_cfg);
    let mut app = App::new(chain_id, rpc_url);

    let mut terminal = ratatui::init();
    let outcome = event_loop(&mut terminal, &mut app, req_tx, resp_rx).await;
    ratatui::restore();
    outcome
}

async fn event_loop(
    terminal: &mut DefaultTerminal,
    app: &mut App,
    req_tx: mpsc::Sender<Request>,
    mut resp_rx: mpsc::Receiver<Response>,
) -> Result<()> {
    if req_tx.send(Request::Connect).await.is_err() {
        app.connection = Connection::Failed("worker stopped".to_string());
        app.status = "Worker stopped unexpectedly".to_string();
    }
    loop {
        while let Ok(response) = resp_rx.try_recv() {
            app.on_response(response);
        }

        let mut requests = Vec::new();
        app.ensure_selected_loaded(&mut requests);
        for request in requests {
            if req_tx.send(request).await.is_err() {
                app.connection = Connection::Failed("worker stopped".to_string());
                app.status = "Worker stopped unexpectedly".to_string();
                break;
            }
        }

        terminal.draw(|frame| ui::draw(frame, app))?;
        if app.should_quit {
            break;
        }

        if event::poll(Duration::from_millis(50))? {
            if let Event::Key(key) = event::read()? {
                if matches!(key.kind, KeyEventKind::Press | KeyEventKind::Repeat) {
                    let mut requests = app.on_key(key);
                    app.ensure_selected_loaded(&mut requests);
                    for request in requests {
                        if req_tx.send(request).await.is_err() {
                            app.connection = Connection::Failed("worker stopped".to_string());
                            app.status = "Worker stopped unexpectedly".to_string();
                            break;
                        }
                    }
                }
            }
        }
    }
    Ok(())
}
