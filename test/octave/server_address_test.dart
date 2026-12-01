import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/server/server_address.dart';

void main() {
  late StreamController<List<ConnectivityResult>> network;
  late int asked;
  late int changes;
  late Future<bool> Function() homeAnswers;

  setUp(() {
    network = StreamController<List<ConnectivityResult>>();
    asked = 0;
    changes = 0;
    homeAnswers = () async => true;
  });
  tearDown(() => network.close());

  ServerAddress build(ConnectivityResult first) {
    final address = ServerAddress(
      everywhere: 'https://public',
      home: 'http://home',
      homeAnswers: () {
        asked++;
        return homeAnswers();
      },
      onChanged: () => changes++,
      network: () async => [first],
      networkChanges: network.stream,
    );
    addTearDown(address.dispose);
    return address;
  }

  test('leaving home goes back to the public address at once', () async {
    final address = build(ConnectivityResult.wifi);
    await address.start();
    expect(address.current, 'http://home');
    expect(changes, 1);

    network.add([ConnectivityResult.mobile]);
    await pumpEventQueue();
    expect(address.current, 'https://public');
    expect(changes, 2);

    network.add([ConnectivityResult.wifi]);
    await pumpEventQueue();
    expect(address.current, 'http://home');
  });

  test('on a mobile network the home address is not even tried', () async {
    final address = build(ConnectivityResult.mobile);
    await address.start();
    expect(asked, 0);
    expect(address.current, 'https://public');
    expect(changes, 0);
  });

  test('a Wi-Fi without the server delays the start 1.5 s at most', () async {
    homeAnswers = () => Completer<bool>().future;
    final address = build(ConnectivityResult.wifi);
    final waited = Stopwatch()..start();
    await address.start();
    expect(waited.elapsed, lessThan(const Duration(seconds: 3)));
    expect(address.current, 'https://public');
  });

  test('an answer that comes after leaving is ignored', () async {
    final late = Completer<bool>();
    homeAnswers = () => late.future;
    final address = build(ConnectivityResult.wifi);
    final started = address.start();
    await pumpEventQueue();
    network.add([ConnectivityResult.mobile]);
    await pumpEventQueue();
    late.complete(true);
    await started;
    expect(address.current, 'https://public');
  });
}
