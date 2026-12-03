import 'dart:async';

/// Brings a server song back after its stream failed, for example in a
/// tunnel. Without it, just_audio moves on to the next songs, which fail
/// the same way, and stops.
///
/// While the server cannot be reached, it waits. When the server answers
/// but the song still fails, the song is at fault: it is skipped.
class PlaybackRecovery {
  PlaybackRecovery({
    required this.serverReachable,
    required this.reload,
    required this.skip,
    required this.giveUp,
    this.delays = const [
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
    ],
    this.maxWait = const Duration(minutes: 10),
  });

  final Future<bool> Function() serverReachable;

  /// Loads the song again where it stopped and plays it. Returns false
  /// when it fails. Must not play once [cancelled] returns true.
  final Future<bool> Function(bool Function() cancelled) reload;

  /// Goes to the next song.
  final Future<void> Function() skip;

  /// Stops trying: playback stays paused where it stopped.
  final void Function() giveUp;

  final List<Duration> delays;
  final Duration maxWait;

  static const _maxSongFailures = 2;
  static const _maxSkips = 3;

  bool _active = false;
  bool get active => _active;

  int _run = 0;
  String? _songId;
  Duration _failedAt = Duration.zero;
  int _songFailures = 0;
  int _skips = 0;

  /// [limit] replaces [maxWait] for this run: a song that never started
  /// gives up sooner, so the person (or the car) can try again.
  Future<void> start(String songId, Duration position,
      {Duration? limit}) async {
    if (_active) return;
    final wait = limit ?? maxWait;
    _active = true;
    final run = ++_run;
    bool cancelled() => run != _run;

    if (songId != _songId) {
      _songId = songId;
      _songFailures = 0;
    }
    _failedAt = position;
    final elapsed = Stopwatch()..start();
    try {
      for (var attempt = 0; elapsed.elapsed < wait; attempt++) {
        await Future<void>.delayed(
            delays[attempt < delays.length ? attempt : delays.length - 1]);
        if (cancelled()) return;
        final reachable = await serverReachable();
        if (cancelled()) return;
        if (!reachable) continue;

        if (_songFailures < _maxSongFailures) {
          _songFailures++;
          final loaded = await reload(cancelled);
          if (loaded || cancelled()) return;
          continue;
        }
        if (_skips >= _maxSkips) break;
        _skips++;
        _active = false;
        await skip();
        return;
      }
      if (!cancelled()) giveUp();
    } finally {
      if (!cancelled()) _active = false;
    }
  }

  /// [songId] plays at [position]. A few seconds past the last failure,
  /// all is well again; right on it, the song may be about to fail again.
  void progressed(String songId, Duration position) {
    if (_active || (_songFailures == 0 && _skips == 0)) return;
    final from = songId == _songId ? _failedAt : Duration.zero;
    if (position < from + const Duration(seconds: 5)) return;
    _songFailures = 0;
    _skips = 0;
  }

  /// The person paused, stopped or chose something else.
  void cancel() {
    _run++;
    _active = false;
  }
}
