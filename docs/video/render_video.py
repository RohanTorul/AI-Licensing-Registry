#!/usr/bin/env python3
"""Render storyboard.html to a silent H.264 MP4 using Playwright + ffmpeg.

Usage:
    python3 docs/video/render_video.py [--output .build/video_silent.mp4]
                                       [--crf 17] [--preset medium]
                                       [--start 0] [--end <seconds>] [--fps 30]

Frames are captured deterministically with window.seek(t) through the Chrome
DevTools Protocol and piped as lossless PNG into ffmpeg (no raw frames on disk).
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import json
import math
import subprocess
import sys
import time
from pathlib import Path

from playwright.async_api import async_playwright

HERE = Path(__file__).resolve().parent
BUILD = HERE / ".build"
BUILD.mkdir(exist_ok=True)


def load_timeline(path: Path) -> dict:
    text = path.read_text(encoding="utf-8").strip()
    start = text.index("{")
    end = text.rindex("}") + 1
    return json.loads(text[start:end])


async def render(args: argparse.Namespace) -> int:
    timeline_path = Path(args.timeline)
    if not timeline_path.is_absolute():
        timeline_path = HERE / timeline_path
    tl = load_timeline(timeline_path)
    fps = int(args.fps or tl.get("fps", 30))
    total = float(tl["duration"])
    start_t = float(args.start or 0.0)
    end_t = min(float(args.end) if args.end is not None else total, total)
    f0 = int(round(start_t * fps))
    f1 = int(round(end_t * fps))
    frames = list(range(f0, f1))
    if not frames:
        print("no frames to render", file=sys.stderr)
        return 1

    output = Path(args.output)
    if not output.is_absolute():
        output = HERE / output
    output.parent.mkdir(parents=True, exist_ok=True)

    ffmpeg_cmd = [
        "ffmpeg",
        "-y",
        "-hide_banner",
        "-loglevel",
        "error",
        "-f",
        "image2pipe",
        "-vcodec",
        "png",
        "-framerate",
        str(fps),
        "-i",
        "-",
        "-an",
        "-c:v",
        "libx264",
        "-preset",
        args.preset,
        "-crf",
        str(args.crf),
        "-pix_fmt",
        "yuv420p",
        "-profile:v",
        "high",
        "-g",
        str(fps * 2),
        "-bf",
        "2",
        "-movflags",
        "+faststart",
        str(output),
    ]
    print("ffmpeg:", " ".join(ffmpeg_cmd), flush=True)
    enc = subprocess.Popen(ffmpeg_cmd, stdin=subprocess.PIPE)

    storyboard_path = Path(args.storyboard)
    if not storyboard_path.is_absolute():
        storyboard_path = HERE / storyboard_path
    url = storyboard_path.as_uri()
    t0 = time.time()
    async with async_playwright() as p:
        browser = await p.chromium.launch(
            args=[
                "--disable-background-timer-throttling",
                "--disable-renderer-backgrounding",
                "--disable-backgrounding-occluded-windows",
                "--force-color-profile=srgb",
            ]
        )
        page = await browser.new_page(viewport={"width": 1920, "height": 1080}, device_scale_factor=1)
        await page.goto(url, wait_until="load")
        await page.evaluate("document.fonts.ready.then(() => true)")
        await page.wait_for_timeout(200)
        cdp = await page.context.new_cdp_session(page)

        total_frames = len(frames)
        for k, i in enumerate(frames):
            t = i / fps
            await page.evaluate("(t) => window.seek(t)", t)
            shot = await cdp.send(
                "Page.captureScreenshot",
                {
                    "format": "png",
                    "fromSurface": True,
                    "optimizeForSpeed": True,
                    "captureBeyondViewport": False,
                },
            )
            png = base64.b64decode(shot["data"])
            try:
                enc.stdin.write(png)
            except BrokenPipeError:
                print("ffmpeg closed the pipe early", file=sys.stderr)
                break
            if (k + 1) % 150 == 0 or k + 1 == total_frames:
                elapsed = time.time() - t0
                rate = (k + 1) / max(elapsed, 1e-6)
                eta = (total_frames - k - 1) / max(rate, 1e-6)
                print(
                    f"frame {k + 1:4d}/{total_frames}  t={t:6.2f}s  "
                    f"{elapsed:6.1f}s elapsed  ({rate:5.1f} fps, ETA {eta:5.0f}s)",
                    flush=True,
                )
        await browser.close()

    try:
        enc.stdin.close()
    except Exception:
        pass
    rc = enc.wait()
    elapsed = time.time() - t0
    print(f"render complete: {total_frames} frames in {elapsed:.1f}s, ffmpeg rc={rc}, output={output}", flush=True)
    return rc


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--output", default=str(BUILD / "video_silent.mp4"))
    ap.add_argument("--storyboard", default="storyboard.html")
    ap.add_argument("--timeline", default="timeline.js")
    ap.add_argument("--start", type=float, default=None)
    ap.add_argument("--end", type=float, default=None)
    ap.add_argument("--fps", type=int, default=None)
    ap.add_argument("--crf", type=int, default=17)
    ap.add_argument("--preset", default="medium")
    args = ap.parse_args()
    return asyncio.run(render(args))


if __name__ == "__main__":
    sys.exit(main())
