import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/playback/playback_recovery.dart';

void main() {
  late List<bool> reachable;
  late List<bool> loads;
  late List<String> events;
  late PlaybackRecovery recovery;

  setUp(() {
    reachable = [];
    loads = [];
    events = [];
    recovery = PlaybackRecovery(
      serverReachable: () async =>
          reachable.isEmpty ? true : reachable.removeAt(0),
      reload: (_) async {
        events.add('reload');
        return loads.isEmpty ? false : loads.removeAt(0);
      },
      skip: () async => events.add('skip'),
      giveUp: () => events.add('give up'),
      delays: const [Duration(milliseconds: 1)],
      maxWait: const Duration(seconds: 2),
    );
  });

  test('waits for the network, then plays the same song again', () async {
    reachable = [false, false, false, false, false];
    loads = [true];

    await recovery.start('a', Duration.zero);

    expect(events, ['reload']);
    expect(recovery.active, isFalse);
  });

  test('skips a song that fails while the server answers', () async {
    await recovery.start('a', Duration.zero);

    expect(events, ['reload', 'reload', 'skip']);
  });

  test('a song that fails again at the same place is skipped', () async {
    loads = [true, true];
    const at = Duration(minutes: 2);

    for (var i = 0; i < 3; i++) {
      await recovery.start('a', at);
      recovery.progressed('a', at + const Duration(seconds: 1));
    }

    expect(events, ['reload', 'reload', 'skip']);
  });

  test('several tunnels during a song do not skip it', () async {
    loads = [true, true, true];

    for (var minute = 1; minute <= 3; minute++) {
      await recovery.start('a', Duration(minutes: minute));
      recovery.progressed('a', Duration(minutes: minute, seconds: 10));
    }

    expect(events, ['reload', 'reload', 'reload']);
  });

  test('does not skip through a whole queue', () async {
    for (final id in ['a', 'b', 'c', 'd']) {
      await recovery.start(id, Duration.zero);
    }

    expect(events.where((e) => e == 'skip').length, 3);
    expect(events.last, 'give up');
  });

  test('a song that never started gives up after its own shorter limit',
      () async {
    reachable = List.filled(100000, false).toList();
    final watch = Stopwatch()..start();

    await recovery.start('a', Duration.zero,
        limit: const Duration(milliseconds: 100));

    expect(events, ['give up']);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('gives up after a long time without network', () async {
    reachable = List.filled(10000, false);
    reachable = reachable.toList();

    await recovery.start('a', Duration.zero);

    expect(events, ['give up']);
  });

  test('does nothing more once cancelled', () async {
    final pending = recovery.start('a', Duration.zero);
    recovery.cancel();
    await pending;

    expect(events, isEmpty);
    expect(recovery.active, isFalse);
  });

  test('a cancelled run does not end the next one', () async {
    final first = recovery.start('a', Duration.zero);
    recovery.cancel();
    loads = [true];
    final second = recovery.start('b', Duration.zero);
    await first;
    expect(recovery.active, isTrue);
    await second;

    expect(events, ['reload']);
  });
}
