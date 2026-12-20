#!/usr/bin/env python3
"""Build narration, soundtrack, timeline and captions for the AILR overview video.

Uses the local Qwen3-TTS-12Hz-1.7B-CustomVoice model (Qwen3-TTS 1.7B) for
narration and synthesises an original ambient soundtrack with NumPy/SciPy
(no third-party audio assets, no cloud TTS).

Outputs (in docs/video) by default for the v3 showcase:
  timeline-v3.js      window.TIMELINE = {...} consumed by storyboard-v3.html
  captions-v3.srt     subtitles (spoken/caption text)
  .build/v3/final_audio_norm.wav  48 kHz stereo loudness-normalised mix
  .build/v3/narration.wav         voice-only track (for inspection)
  narration-v3.md     the script with scene timings
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import scipy.signal as sps
from scipy.ndimage import uniform_filter1d
import soundfile as sf

HERE = Path(__file__).resolve().parent
BUILD = HERE / ".build" / "v3"
TTS_DIR = BUILD / "qwen_tts"
BUILD.mkdir(parents=True, exist_ok=True)
TTS_DIR.mkdir(parents=True, exist_ok=True)

SR = 48000
TTS_SR = 24000
PART_GAP = 0.15


def log(*a):
    print(*a, flush=True)


def trim_silence(x: np.ndarray, sr: int, thresh: float = 0.006, pad: float = 0.04) -> np.ndarray:
    """Trim leading/trailing near-silence, keeping a little padding."""
    env = np.abs(x)
    peak = float(env.max()) or 1.0
    mask = env > thresh * peak
    if not mask.any():
        return x
    idx = np.where(mask)[0]
    a = max(0, int(idx[0] - pad * sr))
    b = min(len(x), int(idx[-1] + pad * sr))
    return x[a:b]


def cache_path(cfg: dict, say: str) -> Path:
    model_id = cfg.get("model", "Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice")
    speaker = cfg.get("speaker", "Aiden")
    language = cfg.get("language", "English")
    instruct = cfg.get("instruct", "")
    key = hashlib.sha1(
        f"{model_id}|{speaker}|{language}|{instruct}|{say}".encode("utf-8")
    ).hexdigest()[:16]
    return TTS_DIR / f"{key}.wav"


def synth_part(model, cfg: dict, say: str) -> np.ndarray:
    speaker = cfg.get("speaker", "Aiden")
    language = cfg.get("language", "English")
    instruct = cfg.get("instruct", "")
    wav_path = cache_path(cfg, say)
    if wav_path.exists():
        data, sr = sf.read(str(wav_path), dtype="float32")
        assert sr == TTS_SR
        return data.astype(np.float64)
    if model is None:
        raise RuntimeError("Qwen model is not loaded for an uncached part")
    import torch
    with torch.inference_mode():
        wavs, sr = model.generate_custom_voice(
            text=say,
            language=language,
            speaker=speaker,
            instruct=instruct,
        )
    assert len(wavs) == 1, len(wavs)
    x = np.asarray(wavs[0], dtype=np.float64)
    if sr != TTS_SR:
        x = sps.resample_poly(x, TTS_SR, int(sr)).astype(np.float64)
        sr = TTS_SR
    assert sr == TTS_SR, sr
    x = trim_silence(x, sr)
    sf.write(str(wav_path), x.astype(np.float32), sr, subtype="PCM_16")
    return x


def build_timeline(cfg: dict, parts_audio: dict) -> dict:
    fps = int(cfg.get("fps", 30))
    scenes_out = []
    t = 0.0
    for scene in cfg["scenes"]:
        lead = float(scene.get("lead", 0.4))
        tail = float(scene.get("tail", 0.5))
        parts = []
        cursor = lead
        for i, part in enumerate(scene["parts"]):
            x = parts_audio[(scene["id"], i)]
            dur = len(x) / TTS_SR
            parts.append(
                {
                    "show": part["show"],
                    "say": part["say"],
                    "start": round(cursor, 4),
                    "end": round(cursor + dur, 4),
                    "dur": round(dur, 4),
                }
            )
            cursor += dur + PART_GAP
        cursor = cursor - PART_GAP if parts else cursor
        raw = cursor + tail
        # quantise scene length up to a frame boundary
        frames = math.ceil(raw * fps - 1e-9)
        duration = frames / fps
        scene_obj = {
            "id": scene["id"],
            "chapter": scene["chapter"],
            "start": round(t, 5),
            "duration": round(duration, 5),
            "end": round(t + duration, 5),
            "audio_start": round(t + lead, 5),
            "audio_end": round(t + cursor, 5),
            "parts": [
                {
                    "show": p["show"],
                    "say": p["say"],
                    "start": round(t + p["start"], 5),
                    "end": round(t + p["end"], 5),
                    "local_start": p["start"],
                    "local_end": p["end"],
                }
                for p in parts
            ],
        }
        scenes_out.append(scene_obj)
        t = round(t + duration, 5)
    return {"fps": fps, "duration": round(t, 5), "scenes": scenes_out}


def build_narration(cfg: dict, timeline: dict, parts_audio: dict) -> np.ndarray:
    total = int(math.ceil(timeline["duration"] * TTS_SR))
    track = np.zeros(total, dtype=np.float64)
    for scene in timeline["scenes"]:
        lead = float(next(s for s in cfg["scenes"] if s["id"] == scene["id"]).get("lead", 0.4))
        local = lead
        for i, p in enumerate(scene["parts"]):
            x = parts_audio[(scene["id"], i)]
            gstart = int(round((scene["start"] + local) * TTS_SR))
            gend = min(total, gstart + len(x))
            track[gstart:gend] += x[: gend - gstart]
            local += len(x) / TTS_SR + PART_GAP
    # remove DC, normalize whole narration to a healthy peak
    track -= track.mean()
    peak = np.abs(track).max()
    if peak > 0:
        track *= 0.86 / peak
    return track


def build_music(duration: float, timeline: dict, sr: int = SR) -> np.ndarray:
    """Original ambient pad + soft chimes, stereo float64 (n,2)."""
    n = int(round(duration * sr))
    t = np.arange(n, dtype=np.float64) / sr
    rng = np.random.default_rng(20261217)

    def mtof(m: float) -> float:
        return 440.0 * 2 ** ((m - 69) / 12)

    # Chord progression (MIDI notes), warm and cinematic: Bm(add9) - G(maj7) - D(add9) - A(sus2)
    chords = [
        [47, 54, 59, 62, 64, 66],  # B2 F#3 B3 D4 E4 F#4
        [43, 50, 55, 59, 62, 66],  # G2 D3 G3 B3 D4 F#4
        [38, 45, 50, 57, 62, 64, 66],  # D2 A2 D3 A3 D4 E4 F#4
        [45, 52, 57, 62, 64, 69],  # A2 E3 A3 D4 E4 A4
    ]
    chord_len = 7.0
    xfade = 1.8
    pad = np.zeros((n, 2), dtype=np.float64)

    def pad_note(freq: float, amp: float, pan: float, t0: int, t1: int) -> None:
        seg = np.arange(t1 - t0, dtype=np.float64)
        tt = seg / sr
        # two slightly detuned voices for chorused warmth, plus soft harmonics
        osc = (
            np.sin(2 * np.pi * freq * tt)
            + np.sin(2 * np.pi * freq * 1.0025 * tt + 0.7)
            + 0.32 * np.sin(2 * np.pi * 2 * freq * tt + 0.3)
            + 0.10 * np.sin(2 * np.pi * 3 * freq * tt + 1.1)
        ) * 0.5
        # slow LFO for gentle movement
        lfo = 1.0 + 0.10 * np.sin(2 * np.pi * 0.11 * tt + rng.uniform(0, 6.28))
        env = np.ones_like(tt)
        attack = int(xfade * 1.5 * sr)
        release = int(xfade * 1.8 * sr)
        attack = min(attack, len(env) // 2)
        release = min(release, len(env) // 2)
        if attack > 0:
            env[:attack] *= 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, attack))
        if release > 0:
            env[-release:] *= 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, release))
        sig = osc * env * lfo * amp
        left = math.sqrt((1.0 - pan) / 2.0)
        right = math.sqrt((1.0 + pan) / 2.0)
        pad[t0:t1, 0] += sig * left
        pad[t0:t1, 1] += sig * right

    # schedule chord events with overlap
    idx = 0
    tc = -xfade
    while tc < duration + xfade:
        chord = chords[idx % len(chords)]
        t0 = max(0, int(round((tc - 0.4) * sr)))
        t1 = min(n, int(round((tc + chord_len + xfade * 1.8) * sr)))
        if t1 > t0:
            for j, m in enumerate(chord):
                f = mtof(m)
                if m < 50:
                    amp = 0.052
                    pan = 0.0
                elif m < 60:
                    amp = 0.042
                    pan = -0.35 + 0.7 * ((j * 37) % 10) / 10.0
                else:
                    amp = 0.030
                    pan = -0.55 + 1.1 * ((j * 53) % 10) / 10.0
                pad_note(f, amp, pan, t0, t1)
        idx += 1
        tc += chord_len

    # gentle low-pass (warmth) — pad already sine-based, this tames transients
    sos = sps.butter(2, 1800, "low", fs=sr, output="sos")
    pad = sps.sosfilt(sos, pad, axis=0)

    # airy tuned noise bed (very low)
    air = rng.normal(0, 1, (n, 2))
    sos_air = sps.butter(2, [300, 2400], "bandpass", fs=sr, output="sos")
    air = sps.sosfilt(sos_air, air, axis=0)
    air *= 0.55
    lfo = 0.5 + 0.5 * np.sin(2 * np.pi * 0.045 * t + 0.8)
    air *= (lfo[:, None] * 0.0028)

    # sparse soft chimes / bells with long decay
    bells = np.zeros((n, 2), dtype=np.float64)
    scale = [74, 78, 81, 83, 88, 86, 78, 81, 74, 76]  # D/F#/A/B/E pitches
    next_bell = 2.0
    k = 0
    scene_starts = [s["start"] for s in timeline["scenes"]]
    while next_bell < duration - 1.0:
        # skip if too close to a scene-start chime (which is placed separately)
        near_scene = any(abs(next_bell - st) < 1.2 for st in scene_starts)
        if not near_scene:
            m = scale[k % len(scale)]
            f = mtof(m)
            t0 = int(next_bell * sr)
            dur_ch = 4.0
            seg = np.arange(int(dur_ch * sr)) / sr
            env = np.exp(-seg * 2.6) * (1 - np.exp(-seg * 45))
            sig = (
                np.sin(2 * np.pi * f * seg)
                + 0.35 * np.sin(2 * np.pi * 2 * f * seg) * np.exp(-seg * 4)
                + 0.12 * np.sin(2 * np.pi * 3 * f * seg) * np.exp(-seg * 7)
            ) * env * 0.018
            pan = -0.35 + 0.7 * ((k * 29) % 10) / 10.0
            g1 = t0
            g2 = min(n, t0 + len(sig))
            if g2 > g1:
                bells[g1:g2, 0] += sig[: g2 - g1] * math.sqrt((1 - pan) / 2)
                bells[g1:g2, 1] += sig[: g2 - g1] * math.sqrt((1 + pan) / 2)
            k += 1
        next_bell += 3.1 + 0.6 * ((k * 13) % 7) / 7.0

    # subtle scene-start chime (landing note, soft)
    chime_notes = [74, 81, 78, 86, 76, 74, 81, 83, 78, 88, 74]
    for i, scene in enumerate(timeline["scenes"]):
        f = mtof(chime_notes[i % len(chime_notes)])
        t0 = int(round((scene["start"] + 0.06) * sr))
        seg = np.arange(int(3.2 * sr)) / sr
        env = np.exp(-seg * 3.2) * (1 - np.exp(-seg * 60))
        sig = (np.sin(2 * np.pi * f * seg) + 0.25 * np.sin(2 * np.pi * 2 * f * seg)) * env * 0.013
        g2 = min(n, t0 + len(sig))
        if g2 > t0:
            pan = -0.2
            bells[t0:g2, 0] += sig[: g2 - t0] * math.sqrt((1 - pan) / 2)
            bells[t0:g2, 1] += sig[: g2 - t0] * math.sqrt((1 + pan) / 2)

    # simple synthetic reverb for bells
    ir_len = int(2.8 * sr)
    tt = np.arange(ir_len) / sr
    ir = rng.normal(0, 1, (ir_len, 2)) * np.exp(-tt * 3.2)[:, None]
    ir = sps.sosfilt(sps.butter(2, [250, 4200], "bandpass", fs=sr, output="sos"), ir, axis=0)
    ir /= np.sqrt((ir**2).sum(axis=0, keepdims=True)) + 1e-9
    bell_rev = np.zeros_like(bells)
    for c in range(2):
        bell_rev[:, c] = sps.fftconvolve(bells[:, c], ir[:, c], mode="full")[:n]
    bell_mix = bells + bell_rev * 0.55

    # low soft sub pulse every 7s (heartbeat-ish, very quiet)
    sub = np.zeros((n, 2), dtype=np.float64)
    pulse_notes = [35, 35, 31, 33]  # B1 B1 G1 A1 approx
    pi = 0
    tp = 0.4
    while tp < duration - 1.5:
        f = mtof(pulse_notes[pi % 4] + 12)  # octave up, B2-ish
        t0 = int(tp * sr)
        seg = np.arange(int(2.8 * sr)) / sr
        env = (1 - np.exp(-seg * 9)) * np.exp(-seg * 2.2)
        sig = np.sin(2 * np.pi * f * seg) * env * 0.022
        g2 = min(n, t0 + len(sig))
        if g2 > t0:
            sub[t0:g2, 0] += sig[: g2 - t0]
            sub[t0:g2, 1] += sig[: g2 - t0]
        pi += 1
        tp += chord_len

    mix = pad + air + bell_mix + sub
    # fade in / out
    fi = int(1.0 * sr)
    fo = int(3.0 * sr)
    mix[:fi] *= np.linspace(0, 1, fi)[:, None] ** 1.5
    mix[-fo:] *= np.linspace(1, 0, fo)[:, None] ** 1.5
    # high-pass rumble
    mix = sps.sosfilt(sps.butter(2, 28, "highpass", fs=sr, output="sos"), mix, axis=0)
    return mix


def to_stereo_48k(narr24: np.ndarray) -> np.ndarray:
    n48 = sps.resample_poly(narr24, 2, 1)
    return np.stack([n48, n48], axis=1)


def srt_time(sec: float) -> str:
    ms = int(round(sec * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"


def wrap_caption(text: str, width: int = 76) -> str:
    words = text.split()
    lines, cur = [], ""
    for w in words:
        if len(cur) + (1 if cur else 0) + len(w) > width and cur:
            lines.append(cur)
            cur = w
        else:
            cur = (cur + " " + w).strip()
    if cur:
        lines.append(cur)
    return "\n".join(lines)


def write_captions(timeline: dict, out_path: Path | None = None) -> None:
    cues = []
    idx = 1
    for scene in timeline["scenes"]:
        for p in scene["parts"]:
            cues.append((p["start"], p["end"], p["show"]))
    # sort (already sequential) and ensure no overlaps
    cues.sort(key=lambda c: c[0])
    out = []
    for i, (s, e, text) in enumerate(cues, 1):
        out.append(f"{i}\n{srt_time(s)} --> {srt_time(e)}\n{wrap_caption(text)}\n")
    target = out_path or (HERE / "captions.srt")
    target.write_text("\n".join(out), encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", default="narration-v3.json", help="scene/narration config file in docs/video")
    ap.add_argument("--timeline-out", default="timeline-v3.js")
    ap.add_argument("--captions-out", default="captions-v3.srt")
    ap.add_argument("--script-out", default="narration-v3.md")
    args = ap.parse_args()
    config_path = Path(args.config)
    if not config_path.is_absolute():
        config_path = HERE / config_path
    timeline_out = Path(args.timeline_out)
    if not timeline_out.is_absolute():
        timeline_out = HERE / timeline_out
    captions_out = Path(args.captions_out)
    if not captions_out.is_absolute():
        captions_out = HERE / captions_out
    script_out = Path(args.script_out)
    if not script_out.is_absolute():
        script_out = HERE / script_out
    t_start = time.time()
    cfg = json.loads(config_path.read_text(encoding="utf-8"))
    model_id = cfg.get("model", "Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice")
    local_model = os.environ.get(
        "QWEN_TTS_MODEL_DIR",
        os.path.expanduser("~/qwen3-tts-models/Qwen3-TTS-12Hz-1.7B-CustomVoice"),
    )
    model_path = local_model if Path(local_model).exists() else model_id
    device = os.environ.get("QWEN_TTS_DEVICE", "cuda:0")
    log(f"Qwen3-TTS model: {model_path} (device={device})")
    log(f"speaker={cfg.get('speaker', 'Aiden')} language={cfg.get('language', 'English')} instruct={cfg.get('instruct', '')!r}")
    qwen = None

    parts_audio = {}
    total_parts = sum(len(s["parts"]) for s in cfg["scenes"])
    n = 0
    for scene in cfg["scenes"]:
        for i, part in enumerate(scene["parts"]):
            n += 1
            t0 = time.time()
            if qwen is None and not cache_path(cfg, part["say"]).exists():
                from qwen_tts import Qwen3TTSModel
                import torch as _torch
                t_load = time.time()
                qwen = Qwen3TTSModel.from_pretrained(
                    model_path,
                    device_map=device,
                    dtype=_torch.bfloat16,
                    attn_implementation="sdpa",
                )
                log(f"Qwen model loaded in {time.time() - t_load:.1f}s")
            x = synth_part(qwen, cfg, part["say"])
            parts_audio[(scene["id"], i)] = x
            log(
                f"[{n:02d}/{total_parts}] {scene['id']}#{i} {len(x)/TTS_SR:5.2f}s "
                f"({time.time()-t0:.1f}s)  {part['show'][:64]}"
            )

    timeline = build_timeline(cfg, parts_audio)
    total = timeline["duration"]
    log(f"TOTAL: {total:.2f}s  ({total/60:.2f} min)  scenes={len(timeline['scenes'])} fps={timeline['fps']}")

    narr24 = build_narration(cfg, timeline, parts_audio)
    narr48 = to_stereo_48k(narr24)
    sf.write(str(BUILD / "narration.wav"), narr48, SR, subtype="PCM_16")

    music = build_music(total, timeline, SR)
    n = len(music)
    if len(narr48) < n:
        narr48 = np.pad(narr48, ((0, n - len(narr48)), (0, 0)))
    else:
        narr48 = narr48[:n]

    # duck music lightly under speech
    mono = np.abs(narr48.mean(axis=1))
    win = int(0.12 * SR)
    env = uniform_filter1d(mono, size=win, mode="nearest")
    env = np.clip(env / (np.percentile(env[env > 1e-5], 90) + 1e-9), 0, 1)
    # smooth envelope
    win2 = int(0.35 * SR)
    env = uniform_filter1d(env, size=win2, mode="nearest")
    music_rms = np.sqrt((music**2).mean())
    target_music_rms = 0.017
    music *= target_music_rms / (music_rms + 1e-9)
    music *= (1.0 - 0.38 * env)[:, None]

    mix = narr48 + music
    peak = np.abs(mix).max()
    if peak > 0.97:
        mix *= 0.97 / peak
    sf.write(str(BUILD / "final_audio.wav"), mix.astype(np.float32), SR, subtype="PCM_16")
    sf.write(str(BUILD / "music.wav"), music.astype(np.float32), SR, subtype="PCM_16")

    # Broadcast-style loudness normalisation (-16 LUFS, -1.5 dBTP) for web/video.
    subprocess.run(
        [
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-i", str(BUILD / "final_audio.wav"),
            "-af", "loudnorm=I=-16:TP=-1.5:LRA=11",
            "-ar", "48000", "-c:a", "pcm_s16le",
            str(BUILD / "final_audio_norm.wav"),
        ],
        check=True,
    )

    timeline_out.write_text(
        "window.TIMELINE = " + json.dumps(timeline, indent=1) + ";\n", encoding="utf-8"
    )
    write_captions(timeline, captions_out)

    # narration.md
    md = ["# AILR showcase video — narration script",
          "",
          f"Engine: Qwen3-TTS (`{cfg.get('model', 'Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice')}`) · speaker `{cfg.get('speaker', 'Aiden')}` · language `{cfg.get('language', 'English')}` · duration {total:.2f}s",
          f"Instruct: {cfg.get('instruct', '')}",
          ""]
    for s in timeline["scenes"]:
        md.append(f"## {s['chapter']}  ({s['start']:.1f}s → {s['end']:.1f}s, {s['duration']:.1f}s)")
        for p in s["parts"]:
            md.append(f"- **{p['start']:.2f}–{p['end']:.2f}** {p['show']}")
        md.append("")
    script_out.write_text("\n".join(md), encoding="utf-8")

    log(f"Audio + timeline done in {time.time()-t_start:.1f}s")
    for s in timeline["scenes"]:
        log(f"  {s['start']:7.2f}–{s['end']:7.2f}  {s['duration']:5.2f}s  {s['chapter']}")


if __name__ == "__main__":
    main()
