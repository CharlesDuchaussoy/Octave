import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Chooses between the address of the server at home and the one that works
/// everywhere, again at each change of network: the home address kept after
/// leaving leaves every song waiting for a server out of reach.
class ServerAddress {
  ServerAddress({
    required this.everywhere,
    required this.home,
    required this.homeAnswers,
    required this.onChanged,
    Future<List<ConnectivityResult>> Function()? network,
    Stream<List<ConnectivityResult>>? networkChanges,
  })  : _network = network ?? Connectivity().checkConnectivity,
        _networkChanges =
            networkChanges ?? Connectivity().onConnectivityChanged,
        _current = everywhere;

  final String everywhere;
  final String home;

  /// Whether the server answers at [home].
  final Future<bool> Function() homeAnswers;
  final void Function() onChanged;

  final Future<List<ConnectivityResult>> Function() _network;
  final Stream<List<ConnectivityResult>> _networkChanges;

  /// At home the server answers much sooner. The Wi-Fi of a car has no such
  /// server, and playback waits for this answer when the app starts.
  static const _homeLimit = Duration(milliseconds: 1500);

  String _current;
  String get current => _current;

  StreamSubscription<List<ConnectivityResult>>? _sub;
  int _run = 0;

  Future<void> start() async {
    _sub = _networkChanges.listen(
      (network) => _choose(network),
      onError: (Object e) => debugPrint('[Server] network unknown: $e'),
    );
    List<ConnectivityResult>? network;
    try {
      network = await _network();
    } catch (e) {
      debugPrint('[Server] network unknown: $e');
    }
    await _choose(network);
  }

  Future<void> _choose(List<ConnectivityResult>? network) async {
    final run = ++_run;
    var answers = false;
    if (_mayBeHome(network)) {
      try {
        answers = await homeAnswers().timeout(_homeLimit);
      } catch (_) {}
    }
    if (run != _run) return;
    final chosen = answers ? home : everywhere;
    if (chosen == _current) return;
    _current = chosen;
    debugPrint('[Server] using the ${answers ? 'home' : 'public'} address');
    onChanged();
  }

  static bool _mayBeHome(List<ConnectivityResult>? network) =>
      network == null ||
      network.any((n) =>
          n != ConnectivityResult.mobile &&
          n != ConnectivityResult.bluetooth &&
          n != ConnectivityResult.none);

  void dispose() {
    _run++;
    _sub?.cancel();
  }
}
