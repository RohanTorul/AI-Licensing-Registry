#[tokio::main]
async fn main() {
    if let Err(err) = ailr_cli::tui::run().await {
        eprintln!("error: {err:#}");
        std::process::exit(1);
    }
}
