//! Ratatui rendering for the registry TUI (pure function of [`App`]).

use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span, Text};
use ratatui::widgets::{Block, Clear, Paragraph, Wrap};
use ratatui::Frame;

use super::model::{truncate_chars, visible_window, App, Cached, Connection, Overlay, Tab};

const CYAN: Color = Color::Cyan;
const GRAY: Color = Color::Gray;

fn bold() -> Style {
    Style::default().add_modifier(Modifier::BOLD)
}

fn cyan() -> Style {
    Style::default().fg(CYAN)
}

pub fn draw(frame: &mut Frame, app: &App) {
    let area = frame.area();
    if area.width < 48 || area.height < 10 {
        frame.render_widget(
            Paragraph::new("Terminal too small — resize to at least 48x10.")
                .wrap(Wrap { trim: true }),
            area,
        );
        return;
    }

    let [header_area, body_area, footer_area] = Layout::vertical([
        Constraint::Length(4),
        Constraint::Min(0),
        Constraint::Length(2),
    ])
    .areas(area);

    draw_header(frame, app, header_area);

    let [list_area, detail_area] =
        Layout::horizontal([Constraint::Percentage(34), Constraint::Percentage(66)])
            .areas(body_area);
    draw_list(frame, app, list_area);
    draw_detail(frame, app, detail_area);
    draw_footer(frame, app, footer_area);

    match &app.overlay {
        Overlay::None => {}
        Overlay::Help => draw_help(frame, area),
        Overlay::Jump { input, error } => draw_jump(frame, app, area, input, error.as_deref()),
    }
}

fn draw_header(frame: &mut Frame, app: &App, area: Rect) {
    let block = Block::bordered().title(" AILR · Open AI Licensing Registry ");
    let inner = block.inner(area);
    frame.render_widget(block, area);
    if inner.height == 0 {
        return;
    }

    let (badge, badge_style) = match &app.connection {
        Connection::Connecting => (
            "● connecting".to_string(),
            Style::default().fg(Color::Yellow),
        ),
        Connection::Online => (
            "● online".to_string(),
            Style::default()
                .fg(Color::Green)
                .add_modifier(Modifier::BOLD),
        ),
        Connection::Failed(err) => (
            format!("● failed: {}", truncate_chars(err, 32)),
            Style::default().fg(Color::Red).add_modifier(Modifier::BOLD),
        ),
    };

    let status_line = Line::from(vec![
        Span::styled(badge, badge_style),
        Span::raw("  "),
        Span::styled(format!("chain {}", app.chain_id), cyan()),
        Span::raw("  "),
        Span::styled(
            format!("RPC {}", truncate_chars(&app.rpc_url, 48)),
            Style::default().fg(GRAY),
        ),
    ]);

    let mut tabs = Vec::new();
    for tab in Tab::ALL {
        if !tabs.is_empty() {
            tabs.push(Span::raw("  "));
        }
        let total = app.tabs[tab.index()].total;
        let label = match total {
            Some(count) => format!(" {} {} ({}) ", tab.index() + 1, tab.title(), count),
            None => format!(" {} {} ", tab.index() + 1, tab.title()),
        };
        let style = if tab == app.tab {
            Style::default().add_modifier(Modifier::REVERSED | Modifier::BOLD)
        } else {
            Style::default().fg(GRAY)
        };
        tabs.push(Span::styled(label, style));
    }
    let tab_line = Line::from(tabs);

    frame.render_widget(
        Paragraph::new(Text::from(vec![status_line, tab_line])),
        inner,
    );
}

fn draw_list(frame: &mut Frame, app: &App, area: Rect) {
    let tab = app.tab;
    let state = app.active_tab();
    let title = match state.total {
        Some(total) => format!(" {} ({}/{}) ", tab.title(), state.selected, total),
        None => format!(" {} ", tab.title()),
    };
    let block = Block::bordered().title(title);
    let inner = block.inner(area);
    frame.render_widget(block, area);
    if inner.height == 0 || inner.width == 0 {
        return;
    }

    match state.total {
        None => {
            let (message, style) = match &app.connection {
                Connection::Connecting => (
                    "Connecting…".to_string(),
                    Style::default().fg(Color::Yellow),
                ),
                Connection::Online => ("Loading…".to_string(), Style::default().fg(GRAY)),
                Connection::Failed(err) => (
                    format!("Not connected: {}", truncate_chars(err, 60)),
                    Style::default().fg(Color::Red),
                ),
            };
            frame.render_widget(Paragraph::new(message).style(style), inner);
        }
        Some(0) => {
            frame.render_widget(
                Paragraph::new(format!("No {} yet.", tab.title().to_lowercase()))
                    .style(Style::default().fg(GRAY)),
                inner,
            );
        }
        Some(total) => {
            let (start, end) = visible_window(total, state.selected, inner.height as usize);
            let mut lines = Vec::new();
            let summary_width = inner.width.saturating_sub(8) as usize;
            for id in start..=end {
                let summary = truncate_chars(&state.summary(id), summary_width);
                let text = format!("{id:>5}  {summary}");
                let style = if id == state.selected {
                    Style::default().add_modifier(Modifier::REVERSED | Modifier::BOLD)
                } else {
                    Style::default()
                };
                lines.push(Line::from(Span::styled(text, style)));
            }
            frame.render_widget(Paragraph::new(Text::from(lines)), inner);
        }
    }
}

fn draw_detail(frame: &mut Frame, app: &App, area: Rect) {
    let tab = app.tab;
    let state = app.active_tab();
    let title = match state.cached(state.selected) {
        Some(Cached::Loaded(detail)) => format!(" {} ", detail.title),
        _ if state.selected == 0 => format!(" Detail — {} ", tab.title()),
        _ => format!(" Detail — {} #{} ", tab.title(), state.selected),
    };
    let block = Block::bordered().title(title);
    let inner = block.inner(area);
    frame.render_widget(block, area);
    if inner.height == 0 || inner.width == 0 {
        return;
    }

    if state.total.is_none() {
        frame.render_widget(
            Paragraph::new("Waiting for connection…").style(Style::default().fg(Color::Yellow)),
            inner,
        );
        return;
    }
    if state.total == Some(0) || state.selected == 0 {
        frame.render_widget(
            Paragraph::new("Nothing selected.").style(Style::default().fg(GRAY)),
            inner,
        );
        return;
    }

    match state.cached(state.selected) {
        None | Some(Cached::Loading) => {
            frame.render_widget(
                Paragraph::new("Loading…").style(Style::default().fg(Color::Yellow)),
                inner,
            );
        }
        Some(Cached::Failed(error)) => {
            let lines = vec![
                Line::from(Span::styled(
                    "Failed to load item.",
                    Style::default().fg(Color::Red).add_modifier(Modifier::BOLD),
                )),
                Line::from(""),
                Line::from(error.clone()),
                Line::from(""),
                Line::from(Span::styled(
                    "Press Enter to retry, or r to refresh.",
                    Style::default().fg(GRAY),
                )),
            ];
            frame.render_widget(
                Paragraph::new(Text::from(lines)).wrap(Wrap { trim: false }),
                inner,
            );
        }
        Some(Cached::Loaded(detail)) => {
            let mut lines: Vec<Line> = detail
                .rows
                .iter()
                .map(|(label, value)| {
                    Line::from(vec![
                        Span::styled(format!("{label:<16}"), cyan()),
                        Span::raw(" "),
                        Span::raw(value.clone()),
                    ])
                })
                .collect();
            if !detail.notes.is_empty() {
                lines.push(Line::from(""));
                lines.push(Line::from(Span::styled(
                    format!("Declared licenses ({})", detail.notes.len()),
                    bold(),
                )));
                for note in &detail.notes {
                    lines.push(Line::from(Span::styled(
                        format!("  {note}"),
                        Style::default().fg(GRAY),
                    )));
                }
            }
            let paragraph = Paragraph::new(Text::from(lines)).wrap(Wrap { trim: false });
            let max_scroll = paragraph
                .line_count(inner.width)
                .saturating_sub(inner.height as usize) as u16;
            let scroll = app.detail_scroll.min(max_scroll);
            frame.render_widget(paragraph.scroll((scroll, 0)), inner);
        }
    }
}

fn draw_footer(frame: &mut Frame, app: &App, area: Rect) {
    let status_style = match &app.connection {
        Connection::Online => Style::default().fg(GRAY),
        Connection::Connecting => Style::default().fg(Color::Yellow),
        Connection::Failed(_) => Style::default().fg(Color::Red),
    };
    let width = area.width.saturating_sub(2) as usize;
    let status_line = Line::from(Span::styled(
        truncate_chars(&app.status, width),
        status_style,
    ));
    let hints = "↑↓/jk move · PgUp/PgDn ±10 · g/G ends · Tab/1-4 tab · Enter reload · [/] scroll · r refresh · / jump · ? help · q quit";
    let hint_line = Line::from(Span::styled(
        truncate_chars(hints, width),
        Style::default().add_modifier(Modifier::DIM),
    ));
    frame.render_widget(
        Paragraph::new(Text::from(vec![status_line, hint_line])),
        area,
    );
}

fn help_line(key: &str, description: &str) -> Line<'static> {
    Line::from(vec![
        Span::styled(format!("{key:<18}"), cyan()),
        Span::raw(description.to_string()),
    ])
}

fn draw_help(frame: &mut Frame, area: Rect) {
    let popup = centered_rect(74, 84, area);
    frame.render_widget(Clear, popup);
    let lines = vec![
        Line::from(Span::styled("registry-tui — read-only inspector", bold())),
        Line::from(""),
        Line::from(Span::styled("Navigation", bold())),
        help_line("↑/k, ↓/j", "Select previous / next id in the active tab"),
        help_line("PgUp / PgDn", "Move selection by 10 ids"),
        help_line("Home/g, End/G", "Jump to first / last id"),
        help_line("Enter", "Reload the selected item"),
        help_line("[ / ]", "Scroll the detail pane up / down"),
        help_line("Tab, Shift-Tab", "Switch tab forward / backward (or h / l)"),
        help_line("1 2 3 4", "Works · Grants · Offers · Manifests"),
        help_line("/", "Open the “jump to id” prompt"),
        help_line("r", "Reconnect and refresh endpoint + totals"),
        Line::from(""),
        Line::from(Span::styled("General", bold())),
        help_line("?", "Toggle this help"),
        help_line("q / Ctrl-C", "Quit"),
        Line::from(""),
        Line::from(Span::styled(
            "Read-only: no transactions are ever sent. On connect the RPC chain id is checked and all registry addresses must hold code. Hashing helpers live in registry-cli.",
            Style::default().fg(GRAY),
        )),
        Line::from(""),
        Line::from(Span::styled("Esc, ? or q closes help.", Style::default().fg(GRAY))),
    ];
    let block = Block::bordered().title(" Help ");
    let paragraph = Paragraph::new(Text::from(lines))
        .block(block)
        .wrap(Wrap { trim: false });
    frame.render_widget(paragraph, popup);
}

fn draw_jump(frame: &mut Frame, app: &App, area: Rect, input: &str, error: Option<&str>) {
    let width = area.width.saturating_sub(4).clamp(24, 58);
    let height = if error.is_some() { 6 } else { 5 };
    let popup = centered_size(width, height, area);
    frame.render_widget(Clear, popup);

    let mut lines = vec![
        Line::from(Span::styled(
            format!("Jump to {} #", app.tab.title()),
            bold(),
        )),
        Line::from(Span::styled(
            format!("{input}_"),
            Style::default().add_modifier(Modifier::BOLD | Modifier::REVERSED),
        )),
    ];
    if let Some(message) = error {
        lines.push(Line::from(Span::styled(
            format!("✗ {message}"),
            Style::default().fg(Color::Red),
        )));
    }
    lines.push(Line::from(Span::styled(
        "Enter jump · Esc cancel · digits only",
        Style::default().fg(GRAY),
    )));
    let block = Block::bordered().title(" Jump ");
    frame.render_widget(
        Paragraph::new(Text::from(lines))
            .block(block)
            .wrap(Wrap { trim: false }),
        popup,
    );
}

fn centered_rect(percent_x: u16, percent_y: u16, area: Rect) -> Rect {
    let width = area.width.saturating_mul(percent_x) / 100;
    let height = area.height.saturating_mul(percent_y) / 100;
    centered_size(width, height, area)
}

fn centered_size(width: u16, height: u16, area: Rect) -> Rect {
    let width = width.min(area.width);
    let height = height.min(area.height);
    Rect::new(
        area.x + (area.width.saturating_sub(width)) / 2,
        area.y + (area.height.saturating_sub(height)) / 2,
        width,
        height,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tui::model::{App, Detail};
    use crate::tui::worker::{Counts, Response};
    use ratatui::backend::TestBackend;
    use ratatui::crossterm::event::{KeyCode, KeyEvent, KeyModifiers};
    use ratatui::Terminal;

    fn key(code: KeyCode) -> KeyEvent {
        KeyEvent::new(code, KeyModifiers::NONE)
    }

    fn render(app: &App, width: u16, height: u16) -> String {
        let backend = TestBackend::new(width, height);
        let mut terminal = Terminal::new(backend).unwrap();
        terminal.draw(|frame| draw(frame, app)).unwrap();
        let buffer = terminal.backend().buffer();
        let mut out = String::new();
        for row in buffer.content().chunks(width as usize) {
            for cell in row {
                out.push_str(cell.symbol());
            }
            out.push('\n');
        }
        out
    }

    fn sample_app() -> App {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(Response::Counts(Counts {
            works: 3,
            grants: 2,
            offers: 1,
            manifests: 1,
        }));
        app.on_response(Response::Item {
            tab: Tab::Works,
            id: 1,
            result: Ok(Detail {
                title: "Work #1".to_string(),
                summary: "Verified  0x1111…222222".to_string(),
                rows: vec![
                    (
                        "claimant".to_string(),
                        "0x1111111111111111111111111111111111111111".to_string(),
                    ),
                    ("status".to_string(), "Verified (2)".to_string()),
                    ("contentHash".to_string(), "0xabc".to_string()),
                ],
                notes: Vec::new(),
            }),
        });
        app
    }

    #[test]
    fn renders_header_tabs_list_and_detail() {
        let app = sample_app();
        let screen = render(&app, 100, 30);
        assert!(screen.contains("Open AI Licensing Registry"));
        assert!(screen.contains("online"));
        assert!(screen.contains("chain 31337"));
        assert!(screen.contains("1 Works (3)"));
        assert!(screen.contains("2 Grants (2)"));
        assert!(screen.contains("Works (1/3)"));
        assert!(screen.contains("Verified"));
        assert!(screen.contains("Work #1"));
        assert!(screen.contains("claimant"));
        assert!(screen.contains("0x1111111111111111111111111111111111111111"));
    }

    #[test]
    fn renders_loading_and_empty_states() {
        // Before any response: connecting, waiting.
        let connecting = App::new(31337, "http://127.0.0.1:8545".into());
        let screen = render(&connecting, 90, 20);
        assert!(screen.contains("connecting"));
        assert!(screen.contains("Connecting…"));
        assert!(screen.contains("Waiting for connection"));

        // Empty works tab: zero counts.
        let mut empty = App::new(31337, "http://127.0.0.1:8545".into());
        empty.on_response(Response::Counts(Counts::default()));
        let screen = render(&empty, 90, 20);
        assert!(screen.contains("No works yet."));
        assert!(screen.contains("Nothing selected."));

        // Counts loaded but the selected detail is still loading.
        let mut loading = App::new(31337, "http://127.0.0.1:8545".into());
        loading.on_response(Response::Counts(Counts {
            works: 1,
            grants: 0,
            offers: 0,
            manifests: 0,
        }));
        let mut requests = Vec::new();
        loading.ensure_selected_loaded(&mut requests);
        let screen = render(&loading, 90, 20);
        assert!(screen.contains("Loading…"));
        assert!(screen.contains("loading…"));
    }

    #[test]
    fn renders_connection_failure_and_detail_error() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(Response::ConnectionFailed(
            "eth_chainId RPC call failed".into(),
        ));
        let screen = render(&app, 100, 24);
        assert!(screen.contains("failed"));
        assert!(screen.contains("Not connected"));
        assert!(screen.contains("Connection failed"));

        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(Response::Counts(Counts {
            works: 1,
            grants: 0,
            offers: 0,
            manifests: 0,
        }));
        app.on_response(Response::Item {
            tab: Tab::Works,
            id: 1,
            result: Err("getWork(1) failed: revert UnknownWork".into()),
        });
        let screen = render(&app, 100, 24);
        assert!(screen.contains("Failed to load item."));
        assert!(screen.contains("getWork(1) failed"));
        assert!(screen.contains("Press Enter to retry"));
    }

    #[test]
    fn renders_manifest_notes_and_grants() {
        let mut app = App::new(31337, "http://127.0.0.1:8545".into());
        app.on_response(Response::Counts(Counts {
            works: 0,
            grants: 0,
            offers: 0,
            manifests: 1,
        }));
        app.on_key(key(KeyCode::Char('4')));
        app.on_response(Response::Item {
            tab: Tab::Manifests,
            id: 1,
            result: Ok(Detail {
                title: "Manifest #1".to_string(),
                summary: "active  licenses=1".to_string(),
                rows: vec![
                    ("operator".to_string(), "0xaaaa".to_string()),
                    ("active".to_string(), "true".to_string()),
                ],
                notes: vec![
                    "#7  Active  active=true  holder=0xbbbb  workId=1  live-for-operator=true"
                        .to_string(),
                ],
            }),
        });
        let screen = render(&app, 110, 24);
        assert!(screen.contains("4 Manifests (1)"));
        assert!(screen.contains("Manifest #1"));
        assert!(screen.contains("Declared licenses (1)"));
        assert!(screen.contains("#7  Active"));
    }

    #[test]
    fn renders_help_overlay_and_closes_it() {
        let mut app = sample_app();
        app.on_key(key(KeyCode::Char('?')));
        let screen = render(&app, 100, 34);
        assert!(screen.contains("Help"));
        assert!(screen.contains("registry-tui"));
        assert!(screen.contains("read-only inspector"));
        assert!(screen.contains("Scroll the detail pane"));

        app.on_key(key(KeyCode::Esc));
        let screen = render(&app, 100, 34);
        assert!(!screen.contains("read-only inspector"));
    }

    #[test]
    fn renders_jump_overlay_and_error() {
        let mut app = sample_app();
        app.on_key(key(KeyCode::Char('/')));
        for c in ['9', '9'] {
            app.on_key(key(KeyCode::Char(c)));
        }
        app.on_key(key(KeyCode::Enter));
        let screen = render(&app, 100, 30);
        assert!(screen.contains("Jump to Works #"));
        assert!(screen.contains("99_"));
        assert!(screen.contains("only 3 entries"));
    }

    #[test]
    fn renders_tiny_terminal_fallback() {
        let app = sample_app();
        let screen = render(&app, 30, 6);
        assert!(screen.contains("Terminal too small"));
    }
}
