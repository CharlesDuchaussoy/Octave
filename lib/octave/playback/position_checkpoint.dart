/// Tells when the playing position is worth saving. The position was only
/// saved on pause, on a song change and when the app left the screen, so a
/// song playing with the screen off restarted from the beginning once
/// Android closed the app. Saving every few seconds of progress keeps the
/// loss small without writing at each position tick.
class PositionCheckpoint {
  PositionCheckpoint({this.every = const Duration(seconds: 5)});

  /// The progress, forward or backward (a seek), that calls for a save.
  final Duration every;

  String? _songId;
  Duration _saved = Duration.zero;

  /// True when [position] of [songId] should be saved now. A new song is
  /// saved at once, so its start is not taken for the old song's place.
  bool due(String songId, Duration position) {
    if (songId != _songId || (position - _saved).abs() >= every) {
      _songId = songId;
      _saved = position;
      return true;
    }
    return false;
  }
}
