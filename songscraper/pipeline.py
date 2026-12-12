"""Run every extractor on one video and merge the results into one playlist."""
from __future__ import annotations

import csv
import io
import re
import shutil
import tempfile
from pathlib import Path
from urllib.parse import quote_plus

from . import fetch
from .textparse import songs_from_text
from .verify import CatalogUnavailable, lookup, norm as _norm, sim, year_hint


def _same_song(a: dict, b: dict) -> bool:
    ta, tb = _norm(a["title"]), _norm(b["title"])
    aa, ab = _norm(a.get("artist", "")), _norm(b.get("artist", ""))
    # straight match, or title/artist written the other way round
    if sim(ta, tb) > 0.85 and (not aa or not ab or sim(aa, ab) > 0.6):
        return True
    if aa and ab and sim(ta, ab) > 0.85 and sim(aa, tb) > 0.85:
        return True
    return False


# Higher = more trustworthy when the same song comes from several places
_SOURCE_RANK = {"audio": 3, "metadata": 2, "caption": 1, "on-screen": 0}


def merge(groups: dict[str, list[dict]]) -> list[dict]:
    merged: list[dict] = []
    for source, songs in groups.items():
        for s in songs:
            s = {**s, "sources": [source]}
            for m in merged:
                if _same_song(m, s):
                    if source not in m["sources"]:
                        # Show the catalog's clean spelling when we have it; otherwise the
                        # spelling from the most reliable source.
                        keep = {k: m[k] for k in ("time", "shazam_url") if m.get(k) not in (None, "")}
                        if s.get("verified") and not m.get("verified"):
                            m.update({k: v for k, v in s.items() if k != "sources" and v})
                        elif not m.get("verified") and \
                                _SOURCE_RANK[source] > max(_SOURCE_RANK[x] for x in m["sources"]):
                            m.update({k: v for k, v in s.items() if k != "sources" and v})
                        m.update(keep)
                        # fill in whatever the kept entry is still missing (e.g. audio's
                        # Shazam link when the screen text found the song first)
                        for k in ("time", "shazam_url", "cover"):
                            if m.get(k) in (None, "") and s.get(k) not in (None, ""):
                                m[k] = s[k]
                        m["sources"].append(source)
                    break
            else:
                merged.append(s)
    # keep the order songs appear in the video; untimed ones (caption, metadata) go last
    merged.sort(key=lambda m: (m.get("time") is None or m.get("time") == "", m.get("time") or 0))
    for m in merged:
        q = f"{m['title']} {m.get('artist', '')}".strip()
        m["links"] = {
            "spotify": f"https://open.spotify.com/search/{quote_plus(q)}",
            "youtube_music": f"https://music.youtube.com/search?q={quote_plus(q)}",
            "apple_music": f"https://music.apple.com/us/search?term={quote_plus(q)}",
        }
    return merged


def _verify(cands: list[dict], year: int | None, keep_unmatched: str = "none") -> list[dict]:
    """Swap each guess for its catalog match. Unmatched guesses are dropped, or kept and
    flagged verified=False when keep_unmatched is "all", or "structured" (only clear
    "Song - Artist" lines). Raises CatalogUnavailable."""
    out = []
    for c in cands:
        variants = c.get("variants") or [c]
        base = {k: v for k, v in c.items() if k not in ("variants",)}
        match = None
        for v in variants[:3]:
            match = lookup(v["title"], v.get("artist", ""), year)
            if match:
                break
        if match:
            out.append({**base, **match, "raw": variants[0]["raw"], "verified": True,
                        "_variants": variants})
        elif keep_unmatched == "all" or (keep_unmatched == "structured" and variants[0].get("artist")):
            out.append({**base, **variants[0], "verified": False})
    return out


def _themed_year(groups: dict[str, list[dict]]) -> int | None:
    """If most matched songs come from one year (a themed list), return that year."""
    years = sorted(s["year"] for g in groups.values() for s in g if s.get("year"))
    if len(years) < 4:
        return None
    mid = years[len(years) // 2]
    near = sum(1 for y in years if abs(y - mid) <= 1)
    return mid if near >= 0.6 * len(years) else None


def _recheck_outliers(groups: dict[str, list[dict]], year: int) -> None:
    """Look up songs that don't fit the theme again, preferring versions from that year
    ("One More Time" -> Daft Punk 2000, not blink-182 2023)."""
    for g in groups.values():
        for i, s in enumerate(g):
            if not s.get("verified") or not s.get("year") or abs(s["year"] - year) <= 1:
                continue
            for v in s.get("_variants", [])[:3]:
                m = lookup(v["title"], v.get("artist", ""), year)
                if m and m.get("year") and abs(m["year"] - year) <= 1:
                    g[i] = {**s, **m}
                    break


def scrape(url: str | None = None, video_path: str | Path | None = None,
           use_caption: bool = True, use_ocr: bool = True, use_audio: bool = True,
           cookies_file: str | None = None, check_catalog: bool = True,
           progress=None) -> dict:
    """Main entry point. Give either a URL or a local video file."""
    say = progress or (lambda msg: None)
    workdir = Path(tempfile.mkdtemp(prefix="songscraper-"))
    errors: list[str] = []
    groups: dict[str, list[dict]] = {}
    info: dict = {}
    try:
        if url:
            say("Downloading video")
            got = fetch.fetch_video(url, workdir, cookies_file)
            video, info = got["path"], got["info"]
        elif video_path:
            video = Path(video_path)
        else:
            raise ValueError("Give a URL or a video file.")

        # 1) Text first: on-screen, caption and post metadata. All local or catalog lookups,
        #    none of it touches Shazam's tight rate limit.
        ocr_clusters, ocr_lines = [], []
        if use_ocr:
            from .ocr import read_video_text
            say("Reading on-screen text")
            try:
                ocr_clusters, ocr_lines = read_video_text(video, progress=say)
            except Exception as e:
                errors.append(f"On-screen text reading failed: {e}")

        caption = fetch.caption_text(info) if info else ""
        meta = fetch.metadata_songs(info) if info else []
        cap_songs = songs_from_text(caption) if use_caption else []
        year = year_hint(caption, *(m["title"] for m in meta), *ocr_lines)

        guesses = {"metadata": meta, "caption": cap_songs, "on-screen": ocr_clusters}
        if check_catalog and any(guesses.values()):
            say("Checking songs against the music catalog")
            try:
                groups["metadata"] = _verify(meta, year)
                groups["caption"] = _verify(cap_songs, year, keep_unmatched="all")
                groups["on-screen"] = _verify(ocr_clusters, year, keep_unmatched="structured")
                if not year:
                    year = _themed_year(groups)
                    if year:
                        _recheck_outliers(groups, year)
            except CatalogUnavailable as e:
                errors.append(f"Couldn't check songs against the catalog, so text results are "
                              f"unchecked and may contain misreadings ({e}).")
                check_catalog = False
        if not check_catalog:
            groups["metadata"] = meta
            groups["caption"] = cap_songs
            groups["on-screen"] = [{**c["variants"][0], "time": c["time"]} for c in ocr_clusters]

        # 2) Audio second. Songs the text already confirmed don't need Shazam to find them
        #    again, so audio only digs deeper where it hears something that isn't on the list.
        known = [x for g in ("on-screen", "caption", "metadata") for x in groups.get(g, [])
                 if x.get("verified")]
        audio_stats: dict = {}
        if use_audio:
            from .audio import songs_from_audio
            say("Listening to audio" + (f" (checking for songs beyond the {len(known)} found in text)"
                                        if known else ""))

            def is_known(title: str, artist: str) -> bool:
                cand = {"title": title, "artist": artist}
                return any(_same_song(k, cand) for k in known)

            try:
                # With a confirmed list, audio is only a cross-check: don't sit out minutes of
                # Shazam refusals for it.
                groups["audio"], note = songs_from_audio(
                    video, progress=say, is_known=is_known if known else None, stats=audio_stats,
                    time_limit=45.0 if known else 150.0)
                if note and known:
                    note = ("Shazam was limiting requests, so audio only double-checked part of "
                            "the video. The song list from the video's text covers the rest.")
                if note:
                    errors.append(note)
            except Exception as e:
                errors.append(f"Audio recognition failed: {e}")

        for g in groups.values():
            for x in g:
                x.pop("_variants", None)
        say("Merging results")
        return {
            "url": url,
            "title": info.get("title") or (Path(video_path).name if video_path else ""),
            "uploader": info.get("uploader") or info.get("channel") or "",
            "caption": caption,
            "year_hint": year,
            "songs": merge({k: v for k, v in groups.items() if v}),
            "by_source": {k: len(v) for k, v in groups.items()},
            "audio_requests": audio_stats.get("requests", 0),
            "audio_chunks": audio_stats.get("chunks", 0),
            "audio_checked": audio_stats.get("checked", 0),
            "errors": errors,
        }
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def to_csv(songs: list[dict]) -> str:
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["title", "artist", "found_by", "time_s", "spotify_search"])
    for s in songs:
        w.writerow([s["title"], s.get("artist", ""), "+".join(s["sources"]),
                    s.get("time", ""), s["links"]["spotify"]])
    return buf.getvalue()


def to_text(songs: list[dict]) -> str:
    """'Artist - Title' per line: paste into TuneMyMusic / Soundiiz to build a real playlist."""
    return "\n".join(
        f"{s['artist']} - {s['title']}" if s.get("artist") else s["title"] for s in songs
    )
