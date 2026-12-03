import 'dart:async';

/// Holds background network work (resumed downloads, library sync) until
/// the first song plays, or [limit] at most. At a cold start in the car,
/// these competed with the first song for a weak mobile connection.
class QuietStart {
  QuietStart({this.limit = const Duration(seconds: 30)});

  static final QuietStart instance = QuietStart();

  final Duration limit;
  final Completer<void> _done = Completer<void>();
  Timer? _timer;

  bool get isOpen => _done.isCompleted;

  /// Completes once a song plays, or [limit] after the first wait.
  Future<void> get done {
    _timer ??= Timer(limit, open);
    return _done.future;
  }

  /// A song plays: background work may start.
  void open() {
    _timer?.cancel();
    if (!_done.isCompleted) _done.complete();
  }
}
