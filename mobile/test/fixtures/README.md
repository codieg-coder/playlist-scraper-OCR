Fixtures recorded from the desktop (Python) version, so the Dart port can be checked
against it:

- `tiktok_9_songs_frames.json`: what the desktop OCR read in each of the 98 frames
  (1 per second) of a 97-second TikTok montage of 9 songs.
- `tiktok_9_songs_clusters.json`: what the desktop voting/filtering made of those frames.
- `difflib_ratios.json`: Python `difflib.SequenceMatcher(None, a, b).ratio()` for 741 pairs.
