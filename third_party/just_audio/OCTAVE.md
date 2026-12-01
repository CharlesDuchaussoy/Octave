# just_audio, modified for Octave

just_audio 0.9.46 by Ryan Heise and contributors (MIT, see LICENSE), without
its example, tests and documentation.

Changed, on Android only:

- `SongCache.java` (new): what is streamed from an address that ends with
  `#octave-cache=<key>` is kept on the phone (500 MB at most, the songs not
  played for the longest go first) and read from there. Other addresses, such
  as radio stations, are streamed as before. An answer that is not audio
  (Subsonic errors come with HTTP 200) is refused, so it is never kept.
- `AudioPlayer.java`: uses it for progressive sources, and forgets a song that
  cannot be read.
- `MainMethodCallHandler.java`: `octaveCacheClear`.
