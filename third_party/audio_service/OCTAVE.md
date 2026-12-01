# audio_service, modified for Octave

audio_service 0.18.19 by Ryan Heise and contributors (MIT, see LICENSE),
without its example, tests and documentation.

Changed, in `android/.../AudioService.java` (`onMediaButtonEvent`):

- The PLAY key only plays and the PAUSE key only pauses. Both toggled
  playback, so a car or headset that sends PLAY while a song plays paused it,
  and one that sends PAUSE while it is paused started it.
- The repeats of a key held down are ignored.
