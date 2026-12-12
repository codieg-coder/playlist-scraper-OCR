Fixtures recorded from the desktop (Python) version, so the Dart port can be checked
against it:

- `tiktok_9_songs_frames.json`: what the desktop OCR read in each of the 98 frames
  (1 per second) of a 97-second TikTok montage of 9 songs.
- `tiktok_9_songs_clusters.json`: what the desktop voting/filtering made of those frames.
- `difflib_ratios.json`: Python `difflib.SequenceMatcher(None, a, b).ratio()` for 741 pairs.
- `title_list_frames.json` / `title_list_clusters.json`: the same for
  `integration_test/videos/title_list.mp4` (40 frames), whose misreads ("bys bys" for
  "Bye bye bye") once let a wrong song through.
