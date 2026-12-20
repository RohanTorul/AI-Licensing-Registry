# AILR overview video (motion-graphics source + outputs)

A narrated, 1920×1080 / 30 fps motion-graphics overview of the AI Licensing Registry,
generated from a deterministic HTML/CSS/JS storyboard. The video is read-only in spirit:
it describes the protocol, it does not mutate anything.

## Deliverables

**Current v3 showcase cut — Qwen3-TTS 1.7B narration + detailed setup & use demos:**

| File | Description |
|---|---|
| `ailr-registry-showcase-1080p.mp4` | **New v3 showcase:** 16 scenes, 6 min 17.5 s, H.264 High, yuv420p, 30 fps, 1920×1080, AAC 48 kHz stereo. Narrated locally with **Qwen3-TTS-12Hz-1.7B-CustomVoice** (Qwen TTS 1.7B). Detailed start-to-finish build/setup/verification plus live claim/offer/rental/transfer/revoke, manifest/coverage/royalty/governance demos captured from a fresh local Anvil run. Size: 92.6 MB |
| `poster-v3.jpg` | Cover frame for the v3 showcase |
| `captions-v3.srt` | Sidecar English subtitles for v3 (captions are also burned in the video) |
| `narration-v3.md` | Full v3 narration script with scene / part timings |
| `narration-v3.json` | v3 script, scene metadata, Qwen model / speaker / language / instruct settings |
| `storyboard-v3.html` | Deterministic v3 storyboard (16 scenes: adds Setup 01 build, Setup 03 verify/handover, 5 audit rows, updated test counts) |
| `timeline-v3.js` | Generated v3 timing data consumed by `storyboard-v3.html` (`window.TIMELINE`) |
| `build_audio_qwen.py` | Qwen3-TTS 1.7B local narration + original synthesised soundtrack + `timeline-v3.js` / SRT generator (cached in `.build/v3/qwen_tts/`) |

**v2 cut (kept, 14 scenes, Kokoro narration):**

| File | Description |
|---|---|
| `ailr-registry-overview-v2-1080p-compact.mp4` | **Recommended compact v2:** same full 14 scenes / demos, H.264 High, yuv420p, 30 fps, 1920×1080, ~3 min 29 s, 19.4 MB (18.5 MiB), 620 kbps video + AAC 112 kbps stereo, VMAF 95.2 vs master |
| `ailr-registry-overview-v2-1080p.mp4` | Full-quality v2 master (kept): H.264 High, yuv420p, 30 fps, 1920×1080, ~3 min 29 s, AAC 48 kHz stereo, 14 scenes, 56.4 MB |
| `poster-v2.jpg` | Cover frame for the v2 cuts |
| `captions-v2.srt` | Sidecar English subtitles for v2 (captions are also burned in the video) |
| `narration-v2.md` | Full v2 narration script with scene / line timings |
| `storyboard-v2.html` | Deterministic v2 storyboard (all 14 scenes, plus embedded live-demo terminal / TUI / governance mocks) |
| `timeline-v2.js` | Generated v2 timing data consumed by `storyboard-v2.html` (`window.TIMELINE`) |
| `narration-v2.json` | v2 script, scene metadata, voice + speed settings |

**Original cut (kept unchanged, 11 scenes, Kokoro narration):**

| File | Description |
|---|---|
| `ailr-registry-overview-1080p.mp4` | Original 11-scene video, ~2 min 19 s |
| `poster.png` / `poster.jpg` | Original cover frame |
| `captions.srt` | Original sidecar English subtitles |
| `narration.md`, `storyboard.html`, `timeline.js`, `narration.json` | Original script, storyboard and timing source |

**Shared build files:**

| File | Description |
|---|---|
| `build_audio.py` | Kokoro-82M TTS narration + original synthesised ambient soundtrack + `timeline*.js` / SRT (configurable via `--config` and output flags; defaults reproduce the original cut; used for v1/v2) |
| `build_audio_qwen.py` | Qwen3-TTS 1.7B (`Qwen3-TTS-12Hz-1.7B-CustomVoice`) local narration + original synthesised soundtrack + `timeline-v3.js` / SRT (defaults target the v3 showcase; caches per-part WAVs in `.build/v3/qwen_tts/`) |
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

### 1b. Qwen3-TTS 1.7B narration (`build_audio_qwen.py`)

The v3 showcase is narrated locally with **Qwen3-TTS 12 Hz 1.7B CustomVoice**
(`Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice`), not Kokoro and not a cloud service.
All 66 narration parts use one consistent speaker (`Aiden`, English) with the
style instruction in `narration-v3.json`:

> “Clear, engaging American technology narrator. Confident, warm, moderate pace,
> crisp pronunciation.”

Each part is synthesised through `qwen_tts.Qwen3TTSModel.generate_custom_voice`,
trimmed, cached by `(model|speaker|language|instruct|say)` hash as a 24 kHz WAV in
`.build/v3/qwen_tts/`, then placed on the 48 kHz stereo timeline with the same
original NumPy/SciPy ambient soundtrack and ffmpeg `loudnorm` (−16 LUFS /
−1.5 dBTP) as the earlier cuts. Final audio is 377.50 s and 72.5 MB WAV before AAC (66 parts, 16 scenes).

Local environment used (Python 3.12, CUDA 12.8, RTX 3070 Ti Laptop 8 GB; no
cloud TTS):

```bash
python3.12 -m venv ~/qwen3-tts-venv
~/qwen3-tts-venv/bin/python -m pip install --index-url https://download.pytorch.org/whl/cu128 \
  torch==2.10.0 torchaudio==2.10.0
~/qwen3-tts-venv/bin/python -m pip install \
  transformers==4.57.3 accelerate==1.12.0 librosa soundfile sox onnxruntime einops
~/qwen3-tts-venv/bin/python -m pip install --no-deps qwen-tts==0.1.1
# download model files into ~/qwen3-tts-models/Qwen3-TTS-12Hz-1.7B-CustomVoice
# (config/generation/merges/tokenizer/vocab/model.safetensors + speech_tokenizer/*)
~/qwen3-tts-venv/bin/huggingface-cli download Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice \
  --local-dir ~/qwen3-tts-models/Qwen3-TTS-12Hz-1.7B-CustomVoice
```

`build_audio_qwen.py` loads the model from `QWEN_TTS_MODEL_DIR` (default
`~/qwen3-tts-models/Qwen3-TTS-12Hz-1.7B-CustomVoice`) with `device_map` from `QWEN_TTS_DEVICE` (default `"cuda:0"`), `torch.bfloat16` and
`attn_implementation="sdpa"`. The model loads lazily and only when an uncached
part exists. FlashAttention-2 is optional
and was not installed; PyTorch SDPA was used. The `qwen-tts` package metadata
lists `gradio` (web UI only); it is not needed for narration and was omitted
with `--no-deps` after installing the inference dependencies above. SoX is only
warned about at import for the 25 Hz tokenizer and is not used by the 12 Hz
CustomVoice path.

```bash
# v3 showcase narration (all files start at docs/video/)
QWEN_TTS_MODEL_DIR=~/qwen3-tts-models/Qwen3-TTS-12Hz-1.7B-CustomVoice \
  ~/qwen3-tts-venv/bin/python build_audio_qwen.py
# -> .build/v3/narration.wav, .build/v3/music.wav, .build/v3/final_audio.wav,
#    .build/v3/final_audio_norm.wav, timeline-v3.js, captions-v3.srt, narration-v3.md
```

Any cached part is reused, so an interrupted build resumes; unambiguous voice
choices (`Aiden`, `Ryan`, `Serena`, etc.) are validated by the model wrapper. The
original/v2 `build_audio.py` (Kokoro-82M) is untouched and still the default for
those cuts.

### 2. Storyboard (`storyboard.html` / `storyboard-v2.html` / `storyboard-v3.html`)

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
- `storyboard-v3.html` is the **16-scene showcase** (66 narration parts, 377.50 s / 6:17.5):
  - Reuses the concept and demo visuals, with fresh wording aligned to the current codebase
    (exclusive `validTo`, `isCoverageValid` in manifest output, five audit reports,
    131 Foundry + 55 Rust = 186 tests, descriptor saved locally rather than auto-published).
  - Adds **SETUP 01 / BUILD & PREREQUISITES** — clone, Foundry/Rust versions, `forge build`,
    `cargo build --release`, 131/55 tests, contract sizes, Anvil startup and `registry-cli setup`.
  - Expands **SETUP 02 / GUIDED DEPLOYMENT** — the six wizard steps (network/RPC, hidden/env
    key + balance, admin/role handover/renounce, token selection, review/simulate/confirm,
    on-chain verification) with fresh captured byte sizes.
  - Adds **SETUP 03 / VERIFY & HANDOVER** — real `[6/6] Verify deployment` output from the
    fresh local Anvil run: four contract code checks, all eight `hasRole` checks, descriptor
    contents and next-step read-only inspection commands.
  - **DEMO 01 / LICENSE LIFECYCLE** and **DEMO 02 / COVERAGE, ROYALTIES & GOVERNANCE** use the
    fresh local run values: 750 mUSDC offer → 100 mUSDC metered usage → 850 mUSDC withdrawn,
    `ExclusiveNotRentable()`, transfer/revoke, manifest coverage, dispute → reinstate → void.
  - The audit close shows all five internal audit reports and 186 tests while keeping the
    “not independently audited / external review required” warning prominent.
  - `window.seek(t)` remains the only animation driver (no CSS transitions/timeouts/rAF);
    top-level `ANIM.setup_build` and `ANIM.setup_verify` call `updateTerminalScroll`.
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

```bash
# v3 showcase (Qwen3-TTS narration, 16 scenes, 6:17.5)
python3 render_video.py --storyboard storyboard-v3.html --timeline timeline-v3.js \
  --output .build/v3/video_v3_silent.mp4
ffmpeg -y -i .build/v3/video_v3_silent.mp4 -i .build/v3/final_audio_norm.wav \
  -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart \
  ailr-registry-showcase-1080p.mp4
# poster: ffmpeg -y -ss 8 -i ailr-registry-showcase-1080p.mp4 -frames:v 1 -q:v 2 poster-v3.jpg
```

Preview a single frame at time `t` (seconds): open the storyboard in a browser and run
`window.seek(42)` in DevTools, or call `window.seek(t)` before any screenshot.

## Notes

- `.build/` is gitignored — it holds cached TTS wavs, preview frames and intermediate audio/video.
- **Upload/media note:** four rendered MP4s are tracked intentionally: the original cut
  (40 MB), v2 master (56.4 MB), v2 compact (19.4 MB) and the new **v3 showcase** (92.6 MB).
  Keep every file below the host's per-file limit (largest file <100 MB); `.gitattributes`
  marks media binary and docs for language statistics. If your host requires Git LFS or
  release assets, convert/upload them per `../CONTRIBUTING.md` — keep all originals; do
  not delete the previous videos. Files are regular Git blobs (no LFS migration has run).
- Facts in the **v3** script/visuals reflect the current repo: internally audited only,
  external audit pending; 131 Foundry + 55 Rust = 186 tests; five internal audit reports;
  fixed/residual status in `docs/codebase/CONCERNS.md`. Live demo values were captured from a
  fresh Anvil chain 31337 deployment via `registry-cli setup` (handover + renounce admin) and
  the `cast`/`registry-cli` seed flow; the terminal/TUI panels are deterministic visual
  representations of those real outputs. The original and v2 videos remain unchanged
  snapshots apart from the project-name rebrand (122 Foundry + 53 Rust = 175 tests,
  four audit passes, Kokoro-82M narration). All four cuts were re-rendered with the
  **AI Licensing Registry (AILR)** name; audio tracks and timings are unchanged.
- Third-party assets: fonts (SIL OFL from the Google Fonts repository); Kokoro-82M voice model
  for v1/v2 (see the kokoro-onnx release for its upstream license);
  **Qwen3-TTS 12 Hz 1.7B CustomVoice** model and `qwen-tts` package for v3 narration
  (Alibaba Qwen, Apache-2.0 per upstream metadata; model files are downloaded locally and
  not vendored in this repo). Everything else — design, animation, soundtrack, narration
  scripts — is original to this repository (MIT).
