r"""Turn an Instagram reel link into: video, caption, transcript, and still frames.

Usage:  reel-tools\venv\Scripts\python.exe reel-tools\reel.py <reel link> [--model small]
Output: reel-tools\out\<reel id>\  (info.json, transcript.txt, frames\*.jpg)
"""
import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

HOME = Path(os.environ["USERPROFILE"])
PKG = Path(os.environ["LOCALAPPDATA"]) / "Microsoft" / "WinGet" / "Packages"
YTDLP = next(PKG.glob("yt-dlp.yt-dlp_*/yt-dlp.exe"))
FFDIR = next(PKG.glob("Gyan.FFmpeg_*/*/bin"))
OUT = HOME / "reel-tools" / "out"

# Always print UTF-8 so Chinese names and captions survive (Windows defaults to cp1252).
sys.stdout.reconfigure(encoding="utf-8")

# Whisper calls ffmpeg by name, so put it on PATH for this run only.
os.environ["PATH"] = str(FFDIR) + os.pathsep + os.environ["PATH"]


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode != 0:
        sys.exit(f"Failed: {cmd[0]}\n{r.stderr[-1500:]}")
    return r.stdout


THUMBS = HOME / "reel-tools" / "thumbs"


def photo_post(a):
    """Instagram photo post / slideshow: caption + all images via Instaloader (no sign-in)."""
    import re
    import instaloader
    import requests
    url = a.url
    if "/share/" in url:
        url = requests.get(url, allow_redirects=True, timeout=20, headers={"User-Agent": "Mozilla/5.0"}).url
    m = re.search(r"/(?:p|reel|reels)/([A-Za-z0-9_-]+)", url)
    if not m:
        sys.exit(f"Failed: could not find the post code in {url}")
    sc = m.group(1)
    L = instaloader.Instaloader(download_videos=False, save_metadata=False, quiet=True)
    p = instaloader.Post.from_shortcode(L.context, sc)
    d = OUT / sc
    (d / "frames").mkdir(parents=True, exist_ok=True)
    caption = p.caption or ""
    keep = {"id": sc, "uploader": p.owner_username, "channel": p.owner_username,
            "upload_date": p.date_utc.strftime("%Y%m%d"), "duration": None,
            "title": caption.split("\n")[0][:120], "description": caption,
            "webpage_url": f"https://www.instagram.com/p/{sc}/", "like_count": p.likes,
            "comment_count": p.comments, "view_count": None, "kind": "photos"}
    (d / "info.json").write_text(json.dumps(keep, indent=2, ensure_ascii=False), encoding="utf-8")

    nodes = list(p.get_sidecar_nodes()) if p.typename == "GraphSidecar" else None
    urls = [n.display_url for n in nodes] if nodes else [p.url]
    for i, u in enumerate(urls, 1):
        f = d / "frames" / f"img{i:02d}.jpg"
        if not f.exists():
            f.write_bytes(requests.get(u, timeout=30).content)

    THUMBS.mkdir(parents=True, exist_ok=True)
    thumb = THUMBS / f"{sc}.jpg"
    first = d / "frames" / "img01.jpg"
    if not thumb.exists() and first.exists():
        run([str(FFDIR / "ffmpeg.exe"), "-y", "-loglevel", "error", "-i", str(first),
             "-vf", "scale='min(720,iw)':-2", "-q:v", "4", str(thumb)])

    if a.quick:
        print(json.dumps({**keep, "thumb": str(thumb) if thumb.exists() else None}, ensure_ascii=False))
        return
    n = len(list((d / "frames").glob("img*.jpg")))
    print(f"FOLDER: {d}")
    print(f"THUMB: {thumb if thumb.exists() else 'none'}")
    print(f"BY: {keep['uploader']}  DATE: {keep['upload_date']}  LIKES: {keep['like_count']}  COMMENTS: {keep['comment_count']}")
    print(f"CAPTION: {caption}")
    print(f"PHOTO POST: {n} images in {d / 'frames'} (img01.jpg ...). No audio. Read every image: the tips are in them.")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--model", default="small", help="whisper model: base, small, medium, turbo")
    ap.add_argument("--every", type=float, default=3.0, help="seconds between still frames")
    ap.add_argument("--quick", action="store_true", help="only caption + cover thumbnail, no download")
    a = ap.parse_args()

    # 1. Resolve share links and get the reel id + caption.
    r = subprocess.run([str(YTDLP), "--no-playlist", "-J", a.url], capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    if r.returncode != 0:
        # Photo posts (single image or slideshow) have no video: yt-dlp can't read them.
        if "No video formats" in r.stderr or "/p/" in a.url or "/share/" in a.url:
            return photo_post(a)
        sys.exit(f"Failed: yt-dlp\n{r.stderr[-1500:]}")
    info = json.loads(r.stdout)
    rid = info["id"]
    d = OUT / rid
    (d / "frames").mkdir(parents=True, exist_ok=True)
    keep = {k: info.get(k) for k in ("id", "uploader", "channel", "upload_date", "duration",
                                      "title", "description", "webpage_url",
                                      "like_count", "comment_count", "view_count")}
    (d / "info.json").write_text(json.dumps(keep, indent=2, ensure_ascii=False), encoding="utf-8")

    # Quick mode: thumbnail + caption only (for the "pending" card).
    if a.quick:
        thumbs = HOME / "reel-tools" / "thumbs"
        thumbs.mkdir(parents=True, exist_ok=True)
        thumb = thumbs / f"{rid}.jpg"
        if not thumb.exists():
            run([str(YTDLP), "--no-playlist", "--skip-download", "--write-thumbnail",
                 "-o", str(d / "cover.%(ext)s"), info["webpage_url"]])
            cover = next(d.glob("cover.*"), None)
            if cover:
                run([str(FFDIR / "ffmpeg.exe"), "-y", "-loglevel", "error", "-i", str(cover),
                     "-vf", "scale='min(720,iw)':-2", "-q:v", "4", str(thumb)])
        print(json.dumps({**keep, "thumb": str(thumb) if thumb.exists() else None}, ensure_ascii=False))
        return

    # 2. Download the video.
    video = d / f"{rid}.mp4"
    if not video.exists():
        run([str(YTDLP), "--no-playlist", "--ffmpeg-location", str(FFDIR),
             "-f", "bv*+ba/b", "--merge-output-format", "mp4", "-o", str(video), info["webpage_url"]])

    # 2b. Small cover thumbnail for the Reel Inbox page (folder Claude can upload from).
    thumbs = HOME / "reel-tools" / "thumbs"
    thumbs.mkdir(parents=True, exist_ok=True)
    thumb = thumbs / f"{rid}.jpg"
    if not thumb.exists():
        run([str(YTDLP), "--no-playlist", "--skip-download", "--write-thumbnail",
             "-o", str(d / "cover.%(ext)s"), info["webpage_url"]])
        cover = next(d.glob("cover.*"), None)
        if cover:
            run([str(FFDIR / "ffmpeg.exe"), "-y", "-loglevel", "error", "-i", str(cover),
                 "-vf", "scale='min(720,iw)':-2", "-q:v", "4", str(thumb)])

    # 3. Still frames for on-screen text.
    run([str(FFDIR / "ffmpeg.exe"), "-y", "-loglevel", "error", "-i", str(video),
         "-vf", f"fps=1/{a.every},scale=540:-2", str(d / "frames" / "f%03d.jpg")])

    # 4. Transcribe locally.
    import whisper
    model = whisper.load_model(a.model)
    res = model.transcribe(str(video), fp16=False)
    lines = [f"[{int(s['start'])//60}:{int(s['start'])%60:02d}] {s['text'].strip()}" for s in res["segments"]]
    (d / "transcript.txt").write_text("\n".join(lines), encoding="utf-8")

    print(f"FOLDER: {d}")
    print(f"THUMB: {thumb if thumb.exists() else 'none'}")
    print(f"BY: {keep['uploader'] or keep['channel']}  DATE: {keep['upload_date']}  LIKES: {keep['like_count']}  COMMENTS: {keep['comment_count']}")
    print(f"CAPTION: {keep['description']}")
    print(f"FRAMES: {len(list((d / 'frames').glob('*.jpg')))} (every {a.every}s)")
    print("TRANSCRIPT:")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
