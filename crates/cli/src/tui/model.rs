//! Pure state model for the registry TUI.
//!
//! Everything in this module is terminal-independent and unit-testable: navigation,
//! selection clamping, caching, overlays and the request/response transitions.

use std::collections::HashMap;

use ratatui::crossterm::event::{KeyCode, KeyEvent, KeyModifiers};

use super::worker::{Request, Response};

/// The four registry views shown as tabs.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Tab {
    Works,
    Grants,
    Offers,
    Manifests,
}

impl Tab {
    pub const ALL: [Tab; 4] = [Tab::Works, Tab::Grants, Tab::Offers, Tab::Manifests];

    pub fn index(self) -> usize {
        match self {
            Tab::Works => 0,
            Tab::Grants => 1,
            Tab::Offers => 2,
            Tab::Manifests => 3,
        }
    }

    pub fn title(self) -> &'static str {
        match self {
            Tab::Works => "Works",
            Tab::Grants => "Grants",
            Tab::Offers => "Offers",
            Tab::Manifests => "Manifests",
        }
    }

    pub fn next(self) -> Tab {
        Tab::ALL[(self.index() + 1) % Tab::ALL.len()]
    }

    pub fn prev(self) -> Tab {
        Tab::ALL[(self.index() + Tab::ALL.len() - 1) % Tab::ALL.len()]
    }

    pub fn from_number(n: u8) -> Option<Tab> {
        match n {
            1 => Some(Tab::Works),
            2 => Some(Tab::Grants),
            3 => Some(Tab::Offers),
            4 => Some(Tab::Manifests),
            _ => None,
        }
    }
}

/// A loaded detail view: a one-line summary for the list and label/value rows
/// plus optional trailing notes (e.g. a manifest's declared licenses).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Detail {
    pub title: String,
    pub summary: String,
    pub rows: Vec<(String, String)>,
    pub notes: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Cached {
    Loading,
    Loaded(Detail),
    Failed(String),
}

/// Per-tab list state and per-id detail cache.
#[derive(Debug, Default)]
pub struct TabState {
    pub total: Option<u64>,
    pub selected: u64,
    pub cache: HashMap<u64, Cached>,
}

impl TabState {
    /// One-line status shown next to an id in the list.
    pub fn summary(&self, id: u64) -> String {
        match self.cache.get(&id) {
            None => "…".to_string(),
            Some(Cached::Loading) => "loading…".to_string(),
            Some(Cached::Loaded(detail)) => detail.summary.clone(),
            Some(Cached::Failed(_)) => "error — press Enter to retry".to_string(),
        }
    }

    pub fn cached(&self, id: u64) -> Option<&Cached> {
        self.cache.get(&id)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Connection {
    Connecting,
    Online,
    Failed(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Overlay {
    None,
    Help,
    Jump {
        input: String,
        error: Option<String>,
    },
}

/// Application state driven by terminal events and worker responses.
pub struct App {
    pub chain_id: u64,
    pub rpc_url: String,
    pub tab: Tab,
    pub tabs: [TabState; 4],
    pub connection: Connection,
    pub status: String,
    pub overlay: Overlay,
    pub detail_scroll: u16,
    pub should_quit: bool,
}

impl App {
    pub fn new(chain_id: u64, rpc_url: String) -> Self {
        Self {
            chain_id,
            rpc_url,
            tab: Tab::Works,
            tabs: std::array::from_fn(|_| TabState::default()),
            connection: Connection::Connecting,
            status: "Connecting to RPC endpoint…".to_string(),
            overlay: Overlay::None,
            detail_scroll: 0,
            should_quit: false,
        }
    }

    pub fn active_tab(&self) -> &TabState {
        &self.tabs[self.tab.index()]
    }

    /// Apply a response from the RPC worker.
    pub fn on_response(&mut self, response: Response) {
        match response {
            Response::Counts(counts) => {
                for tab in Tab::ALL {
                    let total = counts.for_tab(tab);
                    let state = &mut self.tabs[tab.index()];
                    state.total = Some(total);
                    state.selected = if total == 0 {
                        0
                    } else if state.selected == 0 || state.selected > total {
                        1
                    } else {
                        state.selected
                    };
                }
                self.connection = Connection::Online;
                self.status = format!(
                    "Connected — {} works · {} grants · {} offers · {} manifests",
                    counts.works, counts.grants, counts.offers, counts.manifests
                );
            }
            Response::ConnectionFailed(error) => {
                self.connection = Connection::Failed(error.clone());
                self.status = format!("Connection failed: {error}");
            }
            Response::Item { tab, id, result } => {
                let index = tab.index();
                match result {
                    Ok(detail) => {
                        self.tabs[index].cache.insert(id, Cached::Loaded(detail));
                    }
                    Err(error) => {
                        self.tabs[index]
                            .cache
                            .insert(id, Cached::Failed(error.clone()));
                        if tab == self.tab && self.tabs[index].selected == id {
                            self.status =
                                format!("Could not load {} #{}: {}", tab.title(), id, error);
                        }
                    }
                }
            }
        }
    }

    /// Queue a fetch for the active tab's selected item if it has no cache entry yet.
    pub fn ensure_selected_loaded(&mut self, out: &mut Vec<Request>) {
        let tab = self.tab;
        let state = &mut self.tabs[tab.index()];
        let Some(total) = state.total else {
            return;
        };
        if total == 0 || state.selected == 0 || state.selected > total {
            return;
        }
        let id = state.selected;
        if let std::collections::hash_map::Entry::Vacant(entry) = state.cache.entry(id) {
            entry.insert(Cached::Loading);
            out.push(Request::Fetch { tab, id });
        }
    }

    fn switch_tab(&mut self, tab: Tab) {
        if tab != self.tab {
            self.tab = tab;
            self.detail_scroll = 0;
        }
    }

    fn move_selection(&mut self, delta: i64) {
        let index = self.tab.index();
        let Some(total) = self.tabs[index].total else {
            return;
        };
        if total == 0 {
            self.tabs[index].selected = 0;
            return;
        }
        let state = &mut self.tabs[index];
        let current = if state.selected == 0 {
            1
        } else {
            state.selected.min(total)
        } as i128;
        let next = (current + i128::from(delta)).clamp(1, i128::from(total)) as u64;
        if next != state.selected {
            state.selected = next;
            self.detail_scroll = 0;
        }
    }

    fn select(&mut self, id: u64) {
        let index = self.tab.index();
        if let Some(total) = self.tabs[index].total {
            if total == 0 || id == 0 || id > total {
                return;
            }
            if self.tabs[index].selected != id {
                self.tabs[index].selected = id;
                self.detail_scroll = 0;
            }
        }
    }

    fn retry_selected(&mut self) {
        let index = self.tab.index();
        let id = self.tabs[index].selected;
        if id != 0 {
            self.tabs[index].cache.remove(&id);
            self.detail_scroll = 0;
            self.status = format!("Reloading {} #{}…", self.tab.title(), id);
        }
    }

    fn reset_for_refresh(&mut self) {
        for state in &mut self.tabs {
            *state = TabState::default();
        }
        self.connection = Connection::Connecting;
        self.detail_scroll = 0;
        self.status = "Refreshing…".to_string();
    }

    fn validate_jump(&self, input: &str) -> std::result::Result<u64, String> {
        if input.is_empty() {
            return Err("enter a numeric id".to_string());
        }
        let id: u64 = input.parse().map_err(|_| "not a valid id".to_string())?;
        if id == 0 {
            return Err("ids start at 1".to_string());
        }
        match self.tabs[self.tab.index()].total {
            None => Err("not connected yet — press r to refresh".to_string()),
            Some(0) => Err(format!("no {} yet", self.tab.title().to_lowercase())),
            Some(total) if id > total => Err(format!(
                "{} has only {} entries",
                self.tab.title().to_lowercase(),
                total
            )),
            Some(_) => Ok(id),
        }
    }

    fn on_jump_key(&mut self, key: KeyEvent, mut input: String, mut error: Option<String>) {
        match key.code {
            KeyCode::Esc => {
                return;
            }
            KeyCode::Enter => match self.validate_jump(&input) {
                Ok(id) => {
                    let tab = self.tab;
                    self.tabs[tab.index()].selected = id;
                    self.detail_scroll = 0;
                    self.status = format!("Jumped to {} #{}", tab.title(), id);
                    return;
                }
                Err(message) => error = Some(message),
            },
            KeyCode::Backspace => {
                input.pop();
                error = None;
            }
            KeyCode::Char(c) if c.is_ascii_digit() && input.len() < 20 => {
                input.push(c);
                error = None;
            }
            _ => {}
        }
        self.overlay = Overlay::Jump { input, error };
    }

    /// Handle one key press; returns requests that should be sent to the worker.
    pub fn on_key(&mut self, key: KeyEvent) -> Vec<Request> {
        if key.modifiers.contains(KeyModifiers::CONTROL) && key.code == KeyCode::Char('c') {
            self.should_quit = true;
            return Vec::new();
        }

        match std::mem::replace(&mut self.overlay, Overlay::None) {
            Overlay::Help => {
                match key.code {
                    KeyCode::Esc | KeyCode::Char('?') | KeyCode::Char('q') | KeyCode::Enter => {}
                    _ => self.overlay = Overlay::Help,
                }
                return Vec::new();
            }
            Overlay::Jump { input, error } => {
                self.on_jump_key(key, input, error);
                return Vec::new();
            }
            Overlay::None => {}
        }

        match key.code {
            KeyCode::Char('q') => self.should_quit = true,
            KeyCode::Char('?') => self.overlay = Overlay::Help,
            KeyCode::Char('/') => {
                self.overlay = Overlay::Jump {
                    input: String::new(),
                    error: None,
                };
            }
            KeyCode::Tab | KeyCode::Char('l') => self.switch_tab(self.tab.next()),
            KeyCode::BackTab | KeyCode::Char('h') => self.switch_tab(self.tab.prev()),
            KeyCode::Char(c @ '1'..='4') => {
                if let Some(tab) = Tab::from_number(c as u8 - b'0') {
                    self.switch_tab(tab);
                }
            }
            KeyCode::Up | KeyCode::Char('k') => self.move_selection(-1),
            KeyCode::Down | KeyCode::Char('j') => self.move_selection(1),
            KeyCode::PageUp => self.move_selection(-10),
            KeyCode::PageDown => self.move_selection(10),
            KeyCode::Home | KeyCode::Char('g') => self.select(1),
            KeyCode::End | KeyCode::Char('G') => {
                let index = self.tab.index();
                if let Some(total) = self.tabs[index].total {
                    self.select(total);
                }
            }
            KeyCode::Enter => self.retry_selected(),
            KeyCode::Char('r') => {
                self.reset_for_refresh();
                return vec![Request::Connect];
            }
            KeyCode::Char('[') => self.detail_scroll = self.detail_scroll.saturating_sub(1),
            KeyCode::Char(']') => self.detail_scroll = self.detail_scroll.saturating_add(1),
            _ => {}
        }
        Vec::new()
    }
}

/// Format a Unix timestamp as `YYYY-MM-DD HH:MM:SS UTC (unix)`. Zero means "unset".
pub fn fmt_ts(ts: u64) -> String {
    if ts == 0 {
        return "(none)".to_string();
    }
    let days = (ts / 86_400) as i64;
    let secs = ts % 86_400;
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = (if mp < 10 { mp + 3 } else { mp - 9 }) as u32;
    let year = if month <= 2 { y + 1 } else { y };
    let hour = secs / 3_600;
    let minute = (secs % 3_600) / 60;
    let second = secs % 60;
    format!("{year:04}-{month:02}-{day:02} {hour:02}:{minute:02}:{second:02} UTC ({ts})")
}

/// Like [`fmt_ts`] but renders a custom string instead of `(none)` for zero.
pub fn fmt_ts_or(ts: u64, zero: &str) -> String {
    if ts == 0 {
        zero.to_string()
    } else {
        fmt_ts(ts)
    }
}

/// Shorten a hex string (`0x...`) for compact summaries.
pub fn short_hex(value: &str) -> String {
    if value.len() <= 14 {
        return value.to_string();
    }
    format!("{}…{}", &value[..8], &value[value.len() - 6..])
}

/// Truncate to `max` characters, appending `…` when shortened.
pub fn truncate_chars(text: &str, max: usize) -> String {
    if max == 0 {
        return String::new();
    }
    if text.chars().count() <= max {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max.saturating_sub(1)).collect();
    out.push('…');
    out
}

/// Inclusive range of ids to render in a list of `height` rows, keeping `selected` visible.
pub fn visible_window(total: u64, selected: u64, height: usize) -> (u64, u64) {
    if total == 0 || height == 0 {
        return (1, 0);
    }
    let h = height as u64;
    let sel = selected.clamp(1, total);
    let max_start = total.saturating_sub(h).saturating_add(1).max(1);
    let start = sel.saturating_sub(h / 2).clamp(1, max_start);
    let end = (start + h - 1).min(total);
    (start, end)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::crossterm::event::{KeyCode, KeyModifiers};

    fn key(code: KeyCode) -> KeyEvent {
        KeyEvent::new(code, KeyModifiers::NONE)
    }

    fn counts(works: u64, grants: u64, offers: u64, manifests: u64) -> Response {
        Response::Counts(super::super::worker::Counts {
            works,
            grants,
            offers,
            manifests,
        })
    }

    fn detail(title: &str, summary: &str) -> Detail {
        Detail {
            title: title.to_string(),
            summary: summary.to_string(),
            rows: vec![("status".to_string(), "Active".to_string())],
            notes: Vec::new(),
        }
    }

    #[test]
    fn timestamps_format_as_utc() {
        assert_eq!(fmt_ts(0), "(none)");
        assert_eq!(fmt_ts(1), "1970-01-01 00:00:01 UTC (1)");
        assert_eq!(
            fmt_ts(1_700_000_000),
            "2023-11-14 22:13:20 UTC (1700000000)"
        );
        assert_eq!(fmt_ts_or(0, "(perpetual)"), "(perpetual)");
    }

    #[test]
    fn short_hex_and_truncate() {
        assert_eq!(short_hex("0x1234"), "0x1234");
        assert_eq!(
            short_hex("0x1234567890abcdef1234567890abcdef12345678"),
            "0x123456…345678"
        );
        assert_eq!(truncate_chars("hello", 10), "hello");
        assert_eq!(truncate_chars("hello world", 6), "hello…");
        assert_eq!(truncate_chars("abc", 0), "");
    }

    #[test]
    fn visible_window_keeps_selection_in_range() {
        assert_eq!(visible_window(0, 0, 10), (1, 0));
        assert_eq!(visible_window(5, 1, 0), (1, 0));
        assert_eq!(visible_window(3, 2, 10), (1, 3));
        let (start, end) = visible_window(100, 50, 10);
        assert!(start <= 50 && 50 <= end);
        assert!(end - start < 10);
        let (start, end) = visible_window(100, 100, 10);
        assert!(start <= 100 && 100 <= end);
        assert_eq!((start, end), (91, 100));
        let (start, end) = visible_window(100, 1, 10);
        assert_eq!((start, end), (1, 10));
    }

    #[test]
    fn counts_populate_tabs_and_selection() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        assert_eq!(app.connection, Connection::Connecting);
        app.on_response(counts(3, 0, 5, 1));
        assert_eq!(app.connection, Connection::Online);
        assert_eq!(app.tabs[Tab::Works.index()].total, Some(3));
        assert_eq!(app.tabs[Tab::Works.index()].selected, 1);
        assert_eq!(app.tabs[Tab::Grants.index()].total, Some(0));
        assert_eq!(app.tabs[Tab::Grants.index()].selected, 0);
        assert_eq!(app.tabs[Tab::Offers.index()].selected, 1);
        assert_eq!(app.tabs[Tab::Manifests.index()].selected, 1);
        assert!(app.status.contains("3 works"));
    }

    #[test]
    fn navigation_clamps_and_requests_details_lazily() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(counts(3, 2, 0, 0));

        let mut requests = Vec::new();
        app.ensure_selected_loaded(&mut requests);
        assert_eq!(
            requests,
            vec![Request::Fetch {
                tab: Tab::Works,
                id: 1
            }]
        );

        // Already loading: no duplicate request.
        let mut again = Vec::new();
        app.ensure_selected_loaded(&mut again);
        assert!(again.is_empty());

        // Moving down changes selection and resets the detail scroll.
        app.detail_scroll = 4;
        app.on_key(key(KeyCode::Down));
        assert_eq!(app.active_tab().selected, 2);
        assert_eq!(app.detail_scroll, 0);

        // Clamps at the bottom and top.
        app.on_key(key(KeyCode::End));
        assert_eq!(app.active_tab().selected, 3);
        app.on_key(key(KeyCode::Down));
        assert_eq!(app.active_tab().selected, 3);
        app.on_key(key(KeyCode::Home));
        assert_eq!(app.active_tab().selected, 1);
        app.on_key(key(KeyCode::Up));
        assert_eq!(app.active_tab().selected, 1);
        app.on_key(key(KeyCode::Char('j')));
        assert_eq!(app.active_tab().selected, 2);
        app.on_key(key(KeyCode::Char('k')));
        assert_eq!(app.active_tab().selected, 1);
    }

    #[test]
    fn responses_fill_cache_and_summaries() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(counts(2, 0, 0, 0));
        let mut requests = Vec::new();
        app.ensure_selected_loaded(&mut requests);
        app.on_response(Response::Item {
            tab: Tab::Works,
            id: 1,
            result: Ok(detail("Work #1", "Verified")),
        });
        assert_eq!(app.active_tab().summary(1), "Verified");
        match app.active_tab().cached(1) {
            Some(Cached::Loaded(d)) => assert_eq!(d.title, "Work #1"),
            other => panic!("unexpected cache state: {other:?}"),
        }

        // Failed item shows error summary and can be retried with Enter.
        app.on_key(key(KeyCode::Down));
        app.on_response(Response::Item {
            tab: Tab::Works,
            id: 2,
            result: Err("boom".to_string()),
        });
        assert_eq!(app.active_tab().summary(2), "error — press Enter to retry");
        assert!(app.status.contains("boom"));
        app.on_key(key(KeyCode::Enter));
        let mut requests = Vec::new();
        app.ensure_selected_loaded(&mut requests);
        assert_eq!(
            requests,
            vec![Request::Fetch {
                tab: Tab::Works,
                id: 2
            }]
        );
    }

    #[test]
    fn tab_switching_and_number_keys() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(counts(2, 2, 2, 2));
        app.on_key(key(KeyCode::Tab));
        assert_eq!(app.tab, Tab::Grants);
        app.on_key(key(KeyCode::Char('l')));
        assert_eq!(app.tab, Tab::Offers);
        app.on_key(key(KeyCode::BackTab));
        assert_eq!(app.tab, Tab::Grants);
        app.on_key(key(KeyCode::Char('h')));
        assert_eq!(app.tab, Tab::Works);
        app.on_key(key(KeyCode::Char('3')));
        assert_eq!(app.tab, Tab::Offers);
        app.on_key(key(KeyCode::Char('4')));
        assert_eq!(app.tab, Tab::Manifests);
        app.on_key(key(KeyCode::Char('1')));
        assert_eq!(app.tab, Tab::Works);
    }

    #[test]
    fn jump_overlay_validates_and_selects() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(counts(12, 1, 1, 1));
        app.on_key(key(KeyCode::Char('/')));
        assert!(matches!(app.overlay, Overlay::Jump { .. }));

        // non-digits ignored, digits appended
        for c in ['2', 'x', '5'] {
            app.on_key(key(KeyCode::Char(c)));
        }
        assert_eq!(
            app.overlay,
            Overlay::Jump {
                input: "25".to_string(),
                error: None
            }
        );

        // out of range keeps the overlay open with an error
        app.on_key(key(KeyCode::Enter));
        match &app.overlay {
            Overlay::Jump { input, error } => {
                assert_eq!(input, "25");
                assert!(error.as_deref().unwrap_or("").contains("only 12"));
            }
            other => panic!("expected jump overlay, got {other:?}"),
        }

        // backspace then valid id
        app.on_key(key(KeyCode::Backspace));
        app.on_key(key(KeyCode::Enter));
        assert_eq!(app.overlay, Overlay::None);
        assert_eq!(app.active_tab().selected, 2);

        // Esc closes without changing selection
        app.on_key(key(KeyCode::Char('/')));
        app.on_key(key(KeyCode::Char('9')));
        app.on_key(key(KeyCode::Esc));
        assert_eq!(app.overlay, Overlay::None);
        assert_eq!(app.active_tab().selected, 2);
    }

    #[test]
    fn help_overlay_and_quit_keys() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_key(key(KeyCode::Char('?')));
        assert_eq!(app.overlay, Overlay::Help);
        // q closes help without quitting
        app.on_key(key(KeyCode::Char('q')));
        assert_eq!(app.overlay, Overlay::None);
        assert!(!app.should_quit);

        app.on_key(key(KeyCode::Char('q')));
        assert!(app.should_quit);

        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_key(KeyEvent::new(KeyCode::Char('c'), KeyModifiers::CONTROL));
        assert!(app.should_quit);
    }

    #[test]
    fn refresh_resets_state_and_requests_connect() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(counts(2, 2, 2, 2));
        app.on_response(Response::Item {
            tab: Tab::Works,
            id: 1,
            result: Ok(detail("Work #1", "Verified")),
        });
        app.on_key(key(KeyCode::PageDown));
        let requests = app.on_key(key(KeyCode::Char('r')));
        assert_eq!(requests, vec![Request::Connect]);
        assert_eq!(app.connection, Connection::Connecting);
        assert_eq!(app.active_tab().total, None);
        assert!(app.active_tab().cache.is_empty());
    }

    #[test]
    fn connection_failure_is_reported() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(Response::ConnectionFailed("boom".to_string()));
        assert_eq!(app.connection, Connection::Failed("boom".to_string()));
        assert!(app.status.contains("boom"));
        let mut requests = Vec::new();
        app.ensure_selected_loaded(&mut requests);
        assert!(requests.is_empty());
    }

    #[test]
    fn detail_scroll_keys_are_clamped_at_zero() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_key(key(KeyCode::Char('[')));
        assert_eq!(app.detail_scroll, 0);
        app.on_key(key(KeyCode::Char(']')));
        app.on_key(key(KeyCode::Char(']')));
        assert_eq!(app.detail_scroll, 2);
        app.on_key(key(KeyCode::Char('[')));
        assert_eq!(app.detail_scroll, 1);
    }

    #[test]
    fn page_keys_move_selection_by_ten() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(counts(100, 0, 0, 9));
        app.on_key(key(KeyCode::PageDown));
        assert_eq!(app.active_tab().selected, 11);
        app.on_key(key(KeyCode::PageUp));
        assert_eq!(app.active_tab().selected, 1);
        app.on_key(key(KeyCode::End));
        assert_eq!(app.active_tab().selected, 100);
        // Tabs without items ignore navigation keys.
        app.on_key(key(KeyCode::Char('2')));
        app.on_key(key(KeyCode::Down));
        assert_eq!(app.active_tab().selected, 0);
    }
}
