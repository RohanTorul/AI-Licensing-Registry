# AILR overview video (motion-graphics source + outputs)

A narrated, 1920×1080 / 30 fps motion-graphics overview of the Open AI Licensing Registry,
generated from a deterministic HTML/CSS/JS storyboard. The video is read-only in spirit:
it describes the protocol, it does not mutate anything.

## Deliverables

**Current v2 cut (with live demos):**

| File | Description |
|---|---|
| `ailr-registry-overview-v2-1080p-compact.mp4` | **Recommended compact v2:** same full 14 scenes / demos, H.264 High, yuv420p, 30 fps, 1920×1080, ~3 min 29 s, 19.4 MB (18.5 MiB), 620 kbps video + AAC 112 kbps stereo, VMAF 95.2 vs master |
| `ailr-registry-overview-v2-1080p.mp4` | Full-quality v2 master (kept): H.264 High, yuv420p, 30 fps, 1920×1080, ~3 min 29 s, AAC 48 kHz stereo, 14 scenes, ~54 MB |
| `poster-v2.jpg` | Cover frame for the v2 cuts |
| `captions-v2.srt` | Sidecar English subtitles for v2 (captions are also burned in the video) |
| `narration-v2.md` | Full v2 narration script with scene / line timings |
| `storyboard-v2.html` | Deterministic v2 storyboard (all 14 scenes, plus embedded live-demo terminal / TUI / governance mocks) |
| `timeline-v2.js` | Generated v2 timing data consumed by `storyboard-v2.html` (`window.TIMELINE`) |
| `narration-v2.json` | v2 script, scene metadata, voice + speed settings |

**Original cut (kept unchanged):**

| File | Description |
|---|---|
| `ailr-registry-overview-1080p.mp4` | Original 11-scene video, ~2 min 19 s |
| `poster.png` / `poster.jpg` | Original cover frame |
| `captions.srt` | Original sidecar English subtitles |
| `narration.md`, `storyboard.html`, `timeline.js`, `narration.json` | Original script, storyboard and timing source |

**Shared build files:**

| File | Description |
|---|---|
| `build_audio.py` | Kokoro TTS narration + original synthesised ambient soundtrack + `timeline*.js` / SRT (configurable via `--config` and output flags; defaults reproduce the original cut) |
| `render_video.py` | Playwright + CDP frame capture piped into ffmpeg (`--storyboard`, `--timeline`, `--output`) |
| `assets/fonts/` | Inter, Space Grotesk, JetBrains Mono (SIL OFL) |

## How it is built

### 1. Narration + soundtrack (`build_audio.py`)

- **Voice:** local [Kokoro-82M](https://github.com/thewh1teagle/kokoro-onnx) ONNX model
  (`kokoro-v1.0.onnx` + `voices-v1.0.bin`), voice `af_heart`, lang `en-us`, speed `1.18`.
  No cloud TTS is used.
- Each scene is split into short caption-sized parts; each part is synthesised (cached by
  text/voice/speed hash in `.build/tts/`), trimmed, and placed with small gaps. The exact
  timings are written to `timeline.js`, `captions.srt` and `narration.md`.
- The soundtrack is **original and synthesised in NumPy/SciPy** (no third-party audio):
  warm sine-pad chords (Bm add9 → G maj7 → D add9 → A sus2), a soft sub pulse, airy noise bed,
  sparse bells with synthetic reverb and a soft scene-start chime. It is ducked under speech
  and loudness-normalised with ffmpeg `loudnorm` to −16 LUFS / −1.5 dBTP.

Model files are expected in `~/.cache/kokoro` (override with `KOKORO_DIR`):

```bash
mkdir -p ~/.cache/kokoro
curl -L -o ~/.cache/kokoro/kokoro-v1.0.onnx \
  https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx
curl -L -o ~/.cache/kokoro/voices-v1.0.bin \
  https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin
```

Python packages used: `kokoro-onnx`, `onnxruntime`, `soundfile`, `numpy`, `scipy`,
`playwright` (with a Chromium browser installed). `ffmpeg` and `ffprobe` on PATH.

```bash
# original cut (defaults)
python3 build_audio.py
# -> .build/narration.wav, .build/music.wav, .build/final_audio.wav,
#    .build/final_audio_norm.wav, timeline.js, captions.srt, narration.md

# v2 cut with demo scenes
python3 build_audio.py --config narration-v2.json \
  --timeline-out timeline-v2.js --captions-out captions-v2.srt --script-out narration-v2.md
```

### 2. Storyboard (`storyboard.html` / `storyboard-v2.html`)

- 1920×1080 stage. The original storyboard has 11 scenes mirroring `../infographic.html`:
  Title · Thesis · Lifecycle flow · Claim & Verify · Offers & License Tokens · Rights as Token Behaviour ·
  Lifecycle & Disputes · Commitments, Not Prose · Metering & Settlement · Trust & Tooling ·
  Audit Trail & Close.
- `storyboard-v2.html` adds three live-demo scenes before the audit close, using real output
  captured from a local anvil chain (`31337`) run of `registry-cli setup`, `cast`,
  `registry-cli` and `registry-tui`:
  - **Demo 01 / Guided setup** — six-step `registry-cli setup` transcript, simulation/confirm
    gate, four-contract code check and role verification.
  - **Demo 02 / License lifecycle** — claim + verify → offer 750 mUSDC → accept → ERC-4907
    rental → exclusive grant rejects `setUser` (`ExclusiveNotRentable()`) → transferable grant
    transfer + revoke, with a read-only `registry-tui` inspector cycling Works / Grants /
    Offers / Manifests.
  - **Demo 03 / Coverage, royalties & governance** — model manifest declare + coverage anchor,
    100 mUSDC metered usage settled (total withdrawn 850 mUSDC), dispute → reinstate → void,
    and the 175-test evidence card (122 Foundry + 53 Rust, 4 internal audits, external audit
    pending).
- Every animation is a **pure function of time** through `window.seek(t)` — no CSS transitions,
  timeouts, requestAnimationFrame or random layout. That makes frame-by-frame capture exact
  and reproducible.
- Reusable building blocks: `.rv[data-at|data-part]` reveals, `[data-glow-part]` focus states,
  SVG stroke drawing (`pathLength="1"`, `stroke-dashoffset`), moving coin / burst / timeline
  animations, caption scheduler and chapter progress bar.
- Captions are shown inside the stage (burned in) and mirrored in `captions.srt`.

### 3. Frame capture + encode (`render_video.py`)

Playwright launches headless Chromium at 1920×1080, calls `window.seek(i / 30)` per frame,
and captures lossless PNG via the Chrome DevTools Protocol (`Page.captureScreenshot`,
`optimizeForSpeed`, `fromSurface`). PNGs are piped directly into `ffmpeg` (`libx264`,
`-preset medium -crf 17`, yuv420p, High profile, `+faststart`) — no raw frame files on disk.

```bash
# original cut
python3 render_video.py --output .build/video_silent.mp4
ffmpeg -y -i .build/video_silent.mp4 -i .build/final_audio_norm.wav \
  -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart \
  ailr-registry-overview-1080p.mp4

# v2 cut with demos (full-quality master)
python3 render_video.py --storyboard storyboard-v2.html --timeline timeline-v2.js \
  --output .build/video_silent_v2.mp4
ffmpeg -y -i .build/video_silent_v2.mp4 -i .build/final_audio_norm.wav \
  -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart \
  ailr-registry-overview-v2-1080p.mp4

# compact v2 (<20 MB, same 14 scenes and demos) — 2-pass x264 + 112k audio
COMMON="-c:v libx264 -preset slow -b:v 620k -pix_fmt yuv420p -profile:v high \
  -g 60 -bf 3 -refs 4 -x264-params keyint=60:min-keyint=30:aq-mode=3"
ffmpeg -y -i .build/video_silent_v2.mp4 $COMMON -pass 1 -passlogfile .build/compact_pass -an -f mp4 /dev/null
ffmpeg -y -i .build/video_silent_v2.mp4 $COMMON -pass 2 -passlogfile .build/compact_pass -an .build/compact_video.mp4
ffmpeg -y -i .build/compact_video.mp4 -i .build/final_audio_norm.wav \
  -c:v copy -c:a aac -b:a 112k -shortest -movflags +faststart \
  ailr-registry-overview-v2-1080p-compact.mp4
```

Preview a single frame at time `t` (seconds): open the storyboard in a browser and run
`window.seek(42)` in DevTools, or call `window.seek(t)` before any screenshot.

## Notes

- `.build/` is gitignored — it holds cached TTS wavs, preview frames and intermediate audio/video.
- **Upload/media note:** the three rendered MP4s are tracked intentionally (original 40 MB,
  v2 master 56.5 MB, v2 compact 19.4 MB; ~116 MB total; largest file below GitHub's
  100 MB per-file limit). `.gitattributes` marks media binary and docs for language
  statistics. If your host requires Git LFS or release assets, convert/upload them per
  `../CONTRIBUTING.md` — keep the originals; do not delete the previous videos.
  The files are regular Git blobs at this commit (no LFS pointer migration has been run).
- Facts in the script/visuals mirror the repository at generation time (including the current
  limits: internally audited only, external audit pending; 122 Foundry + 53 Rust = 175 tests and
  four internal audit passes in the video snapshot). Later `AUDIT-FOLLOWUP-4.md`, the resulting
  fixes and updated test counts (131 Foundry + 55 Rust = 186) are documented in `README.md`,
  `SECURITY.md` and `docs/codebase/`; the rendered videos were intentionally kept unchanged.
- Third-party assets: fonts (SIL OFL from the Google Fonts repository) and the Kokoro-82M
  voice model (see the kokoro-onnx release for its upstream license). Everything else — design,
  animation, soundtrack, narration script — is original to this repository (MIT).
