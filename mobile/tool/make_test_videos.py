"""Make the synthetic test videos used by integration_test/ (no real TikToks in the repo).

    python3 tool/make_test_videos.py integration_test/videos

Needs Pillow and ffmpeg. Writes title_list.mp4: a numbered list of song titles only
(no artists) that fills in one song every 4 s, in white text with a faint shadow over a
pale moving background, under a "Songs turning 26 years old in 2026" heading in a white
box. That mimics the style of real "songs turning N years old" TikToks, the hardest case
for on-screen text reading.

Also writes tones.mp4: 20 s of a plain background over a stereo AAC soundtrack that is a
440 Hz tone for 10 s, then 880 Hz, to check that audio clips are cut from the right time.
"""
import glob
import math
import random
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SONGS = ["Bye bye bye", "Kryptonite", "Oops I did it again", "Ms Jackson",
         "Who let the dogs out", "The real slim shady", "In the end", "It's my life",
         "One more time"]
W, H, FPS, PER_SONG = 720, 1280, 10, 4


def font(size, bold=False):
    fonts = sorted(glob.glob("/usr/share/fonts/**/*.ttf", recursive=True))
    pick = [f for f in fonts if ("Bold" in f) == bold and "Sans" in f] or fonts
    return ImageFont.truetype(pick[0], size)


def background(t):
    """Pale, low-contrast footage that keeps moving (like a car interior)."""
    random.seed(int(t * FPS))
    im = Image.new("RGB", (W // 8, H // 8))
    px = im.load()
    for y in range(H // 8):
        for x in range(W // 8):
            v = 175 + 25 * math.sin(x / 9 + t * 0.8) + 20 * math.cos(y / 13 - t * 0.5)
            px[x, y] = (int(v - 8), int(v), int(v + 12))
    im = im.resize((W, H), Image.BILINEAR)
    d = ImageDraw.Draw(im)
    for _ in range(6):  # soft blobs drifting around
        x, y, s = random.randint(0, W), random.randint(300, H), random.randint(60, 200)
        d.ellipse([x, y, x + s, y + s], fill=(150, 155, 165))
    return im.filter(ImageFilter.GaussianBlur(6))


def main(out_dir):
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    head, item, num = font(34, bold=True), font(30, bold=True), font(28, bold=True)
    total = (len(SONGS) + 1) * PER_SONG
    with tempfile.TemporaryDirectory() as td:
        for f in range(total * FPS):
            t = f / FPS
            im = background(t)
            d = ImageDraw.Draw(im)
            for i, line in enumerate(["Songs turning 26 years old in", "2026"]):
                w = d.textlength(line, font=head)
                x, y = (W - w) / 2, 150 + i * 52
                d.rounded_rectangle([x - 14, y - 6, x + w + 14, y + 44], 10, fill="white")
                d.text((x, y), line, font=head, fill="black")
            shown = min(len(SONGS), int(t // PER_SONG) + 1) if t >= 1 else 0
            d.rectangle([92, 290, 122, 290 + 44 * len(SONGS)], fill="white")  # number column
            for i, song in enumerate(SONGS):
                y = 294 + i * 44
                d.text((100, y), str(i + 1), font=num, fill="black")
                if i < shown:
                    d.text((136, y + 2), song, font=item, fill=(40, 40, 50))  # faint shadow
                    d.text((134, y), song, font=item, fill="white")
            im.save(f"{td}/f{f:05d}.png")
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(FPS), "-i",
                        f"{td}/f%05d.png", "-c:v", "libx264", "-crf", "30", "-preset", "slow",
                        "-pix_fmt", "yuv420p", str(out / "title_list.mp4")], check=True)
    print("wrote", out / "title_list.mp4")

    subprocess.run([
        "ffmpeg", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", "color=c=0x202030:s=360x640:r=10:d=20",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=10",
        "-f", "lavfi", "-i", "sine=frequency=880:sample_rate=44100:duration=10",
        "-filter_complex", "[1][2]concat=n=2:v=0:a=1,aformat=channel_layouts=stereo[a]",
        "-map", "0:v", "-map", "[a]", "-c:v", "libx264", "-crf", "35", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-b:a", "64k", "-shortest", str(out / "tones.mp4"),
    ], check=True)
    print("wrote", out / "tones.mp4")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "integration_test/videos")
